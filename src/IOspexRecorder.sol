pragma solidity ^0.8.26;

/// @notice What a call did. The event carries these numbers: 0 open, 1 seal, 2 reveal.
enum Action {
    Open,
    Seal,
    Reveal
}

/// @notice Where an entry stands. `getRecord` returns these numbers: 0 absent, 1 open, 2 sealed, 3 opened.
///         Open and opened are different facts: an open entry's answer was public before its game's start, and an
///         opened one was sealed before the start and made public at the start or after it.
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
/// @notice Anyone records under their own address, and nobody records under another's. An entry is never changed
///         or removed, except that a sealed one is opened once, by its author. There is no owner, no fee and no
///         money. The contract checks when an entry came and from whom. It does not read the answer.
interface IOspexRecorder {
    /// @notice The one event, sent once by each call that succeeds.
    /// @param author The address that sent the call.
    /// @param gameId The game's id in the games set.
    /// @param format The identifier of the format that the answer is written in. The contract knows no formats.
    /// @param commitment What the entry is found by, together with the three fields above.
    /// @param action What the call did.
    /// @param start The game's start as the games set gave it when the entry was made, in seconds. A reveal
    ///        carries that same start and never a newer one.
    /// @param answer The answer's text; empty for a seal.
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

    /// @notice This very entry is there already.
    error AlreadyRecorded(bytes32 entryKey);

    /// @notice The games set refused a read. It refuses both for an id that is not a game, and the start for a
    ///         game that has none written.
    error GameReadFailed(uint256 gameId, GameRead read);

    /// @notice The game's status is not 2, verified.
    error GameNotVerified(uint256 gameId, uint256 status);

    /// @notice The game's start has come. A start of zero, which is no start, is refused by this name too.
    error TooLate(uint256 gameId, uint64 start);

    /// @notice The sender has no sealed entry for what the reveal gave: the game, the format, the answer and the
    ///         salt. It was never sealed, one of the four differs, or it is opened already.
    error NotSealed(bytes32 entryKey);

    /// @notice A reveal before the start that was saved with the entry.
    error TooEarly(uint64 start);

    /// @notice Records an answer that everyone can read at once.
    /// @dev The game must be verified in the games set, and its start must still be ahead.
    /// @param answer 1 to 4,096 bytes of text.
    /// @return commitment The entry's commitment: `commitmentOf` with the sender and a salt of zero.
    function open(uint256 gameId, bytes32 format, string calldata answer) external returns (bytes32 commitment);

    /// @notice Records that an answer exists, without showing it.
    /// @dev The game must be verified in the games set, and its start must still be ahead. The commitment is
    ///      `commitmentOf` with the sender, the answer and a secret salt. Nothing here can check it: one that was
    ///      worked out wrongly, or with a salt of zero, is recorded and can never be opened.
    function seal(uint256 gameId, bytes32 format, bytes32 commitment) external;

    /// @notice Opens a sealed entry of the sender's, at its saved start or after it. There is no last day for it.
    /// @dev A call sent before the start is refused, but its text is public from the moment it is sent.
    /// @param answer The exact bytes that the commitment was worked out from.
    /// @param salt The exact salt that the commitment was worked out from; never zero.
    function reveal(uint256 gameId, bytes32 format, string calldata answer, bytes32 salt) external;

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
