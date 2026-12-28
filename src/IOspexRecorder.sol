// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

/// @notice What a call did. The event carries these numbers: 0 open, 1 seal, 2 reveal.
enum Action {
    Open,
    Seal,
    Reveal
}

/// @notice Where an entry stands. `getRecord` returns these numbers: 0 absent, 1 open, 2 sealed, 3 opened.
///         Open and opened are different facts: an open entry came with its answer before its game's start, and an
///         opened one came with a commitment alone and was revealed at the start or after it.
enum State {
    Absent,
    Open,
    Sealed,
    Opened
}

/// @notice Which of the two reads of the games set failed: 0 the game's status, 1 its start.
enum GameRead {
    Status,
    Start
}

/// @title The recorder: picks on games, written to the chain before the game starts
/// @notice An entry stands under the address that sent it, or under the one that signed it for another to send, and
///         under no other. It is never changed or removed, except that a sealed one is opened once. There is no
///         owner, no fee and no money. The contract checks when an entry came and from whom. It does not read the
///         answer.
interface IOspexRecorder {
    /// @notice The one event, sent once by each `open`, `seal`, `openFor`, `sealFor` and `reveal` that succeeds. The
    ///         reads send none.
    /// @param author The address that the entry stands under. Who sent the call is the transaction's to say.
    /// @param gameId The game's id in the games set.
    /// @param format The identifier of the format that the answer is written in. The contract knows no formats.
    /// @param commitment What the entry is found by, together with the three fields above.
    /// @param action What the call did.
    /// @param start The game's start as the games set gave it when the entry was made, in seconds. A reveal
    ///        carries that same start and never a newer one.
    /// @param answer The answer, byte for byte as it was sent; empty for a seal.
    /// @param salt The salt that a reveal gave; zero for the other two.
    event Recorded(
        address indexed author,
        uint256 indexed gameId,
        bytes32 indexed format,
        bytes32 commitment,
        Action action,
        uint64 start,
        string answer,
        bytes32 salt
    );

    /// @notice The games address given at deployment holds no contract.
    error GamesNotContract(address games);

    /// @notice A new entry names no format.
    error ZeroFormat();

    /// @notice The answer has no bytes.
    error EmptyAnswer();

    /// @notice The answer is longer than 4,096 bytes; `length` is its own, in bytes.
    error AnswerTooLarge(uint256 length);

    /// @notice A seal with a commitment of zero.
    error ZeroCommitment();

    /// @notice A reveal with a salt of zero, which is the salt of an open entry.
    error ZeroSalt();

    /// @notice The signature's expiry has come.
    error SignatureExpired(uint256 expiry);

    /// @notice The signature is not `author`'s over these very fields, for this kind of entry, at this recorder and
    ///         on this chain. No key's signature is that of a contract's address, so a contract records by `open` and
    ///         `seal`.
    error NotSignedByAuthor(address author);

    /// @notice This very entry is there already.
    error AlreadyRecorded(bytes32 entryKey);

    /// @notice The games set refused a read. It refuses both for an id that is not a game, and the start for a
    ///         game that has none written.
    error GameReadFailed(uint256 gameId, GameRead read);

    /// @notice The game's status is not 2, verified.
    error GameNotVerified(uint256 gameId, uint256 status);

    /// @notice The game's start has come. A start of zero, which is no start, is refused by this name too.
    error TooLate(uint256 gameId, uint64 start);

    /// @notice There is no sealed entry for what the reveal gave: the author, the game, the format, the answer and
    ///         the salt. It was never sealed, one of the five differs, or it is opened already.
    error NotSealed(bytes32 entryKey);

    /// @notice A reveal before the start that was saved with the entry.
    error TooEarly(uint64 start);

    /// @notice Records an answer that everyone can read at once, under the sender.
    /// @dev The game must be verified in the games set, and its start must still be ahead.
    /// @param answer 1 to 4,096 bytes. They need not be text.
    /// @return commitment The entry's commitment: `commitmentOf` with the author and a salt of zero.
    function open(uint256 gameId, bytes32 format, string calldata answer) external returns (bytes32 commitment);

    /// @notice Records a commitment, without showing an answer, under the sender. It does not say that there is one.
    /// @dev The game must be verified in the games set, and its start must still be ahead. The commitment is meant to
    ///      be `commitmentOf` with the author, the answer and a secret salt. Nothing here can check that: one that
    ///      was worked out wrongly, or with a salt of zero, is recorded and can never be opened.
    function seal(uint256 gameId, bytes32 format, bytes32 commitment) external;

    /// @notice `open` for an author who signed it. Anyone may send it, and the sender pays the network's fee.
    /// @dev The signature is over the EIP-712 type
    ///      `Open(address author,uint256 gameId,bytes32 format,string answer,uint256 expiry)` in the domain that
    ///      `eip712Domain` gives. It is 65 bytes long: `r`, `s` in the lower half, and `v`, 27 or 28. The key's
    ///      address must be `author`. No contract is asked, and the code at `author` is not looked at.
    /// @param expiry The first second at which the signature is taken no more.
    function openFor(
        address author,
        uint256 gameId,
        bytes32 format,
        string calldata answer,
        uint256 expiry,
        bytes calldata signature
    ) external returns (bytes32 commitment);

    /// @notice `seal` for an author who signed it. Anyone may send it, and the sender pays the network's fee.
    /// @dev As `openFor`, over the EIP-712 type
    ///      `Seal(address author,uint256 gameId,bytes32 format,bytes32 commitment,uint256 expiry)`.
    /// @param expiry The first second at which the signature is taken no more.
    function sealFor(
        address author,
        uint256 gameId,
        bytes32 format,
        bytes32 commitment,
        uint256 expiry,
        bytes calldata signature
    ) external;

    /// @notice Opens a sealed entry, at its saved start or after it. There is no last day for it, and anyone who
    ///         holds the answer and the salt may send it.
    /// @dev A call sent before the start is refused, but the answer's bytes and the salt are public from the moment
    ///      it is sent.
    /// @param author The address that the sealed entry stands under.
    /// @param answer The exact bytes that the commitment was worked out from.
    /// @param salt The exact salt that the commitment was worked out from; never zero.
    function reveal(address author, uint256 gameId, bytes32 format, string calldata answer, bytes32 salt) external;

    /// @notice The games set that every new entry is checked against. It is fixed at deployment.
    function games() external view returns (address);

    /// @notice One entry's saved start and its state; zero and absent when there is no such entry.
    function getRecord(address author, uint256 gameId, bytes32 format, bytes32 commitment)
        external
        view
        returns (uint64 start, State state);

    /// @notice The commitment for an answer: the Keccak-256 of the ABI encoding of nine words, which are the
    ///         Keccak-256 of the text `OspexRecorder.answer.v1`, the chain's id, this contract's address, the
    ///         games set's address, the author, the game's id, the format, the Keccak-256 of the answer's bytes,
    ///         and the salt.
    /// @dev It checks nothing and refuses nothing. Asking a node for it shows that node the answer and the salt,
    ///      so a sealed entry's commitment is better worked out at home.
    function commitmentOf(address author, uint256 gameId, bytes32 format, string calldata answer, bytes32 salt)
        external
        view
        returns (bytes32);
}
