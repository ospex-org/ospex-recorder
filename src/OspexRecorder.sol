pragma solidity 0.8.26;

import {IGames} from "./IGames.sol";
import {Action, GameRead, IOspexRecorder, State} from "./IOspexRecorder.sol";

/// @title The recorder
/// @dev The only calls out are the two static reads of the games set, so nothing can come back in and there is no
///      guard against it. The functions below the three calls take the author as an argument, and the three calls
///      give them the sender.
contract OspexRecorder is IOspexRecorder {
    /// @dev What is stored for an entry, in one word.
    struct Entry {
        uint64 start;
        State state;
    }

    /// @dev The first word of every commitment, so that no other contract's hash can be taken for one.
    bytes32 private constant DOMAIN = keccak256("OspexRecorder.answer.v1");

    uint256 private constant MAX_ANSWER_BYTES = 4096;

    /// @dev The salt of every open entry. A reveal refuses it, so an open entry's answer opens no sealed one.
    bytes32 private constant OPEN_SALT = bytes32(0);

    /// @dev The one status that admits an entry, in the games set's numbers.
    uint8 private constant VERIFIED = 2;

    IGames private immutable i_games;

    mapping(bytes32 entryKey => Entry entry) private s_entries;

    /// @param games_ The games set that every new entry is checked against, for good.
    constructor(address games_) {
        if (games_.code.length == 0) revert GamesNotContract(games_);
        i_games = IGames(games_);
    }

    /// @inheritdoc IOspexRecorder
    function open(uint256 gameId, bytes32 format, string calldata answer) external returns (bytes32 commitment) {
        return _open(msg.sender, gameId, format, answer);
    }

    /// @inheritdoc IOspexRecorder
    function seal(uint256 gameId, bytes32 format, bytes32 commitment) external {
        _seal(msg.sender, gameId, format, commitment);
    }

    /// @inheritdoc IOspexRecorder
    function reveal(uint256 gameId, bytes32 format, string calldata answer, bytes32 salt) external {
        _reveal(msg.sender, gameId, format, answer, salt);
    }

    /// @inheritdoc IOspexRecorder
    function games() external view returns (address) {
        return address(i_games);
    }

    /// @inheritdoc IOspexRecorder
    function getRecord(address author, uint256 gameId, bytes32 format, bytes32 commitment)
        external
        view
        returns (uint64 start, State state)
    {
        Entry storage entry = s_entries[_entryKey(author, gameId, format, commitment)];
        return (entry.start, entry.state);
    }

    /// @inheritdoc IOspexRecorder
    function commitmentOf(address author, uint256 gameId, bytes32 format, string calldata answer, bytes32 salt)
        public
        view
        returns (bytes32)
    {
        bytes32 answerHash = keccak256(bytes(answer));
        return keccak256(
            abi.encode(DOMAIN, block.chainid, address(this), address(i_games), author, gameId, format, answerHash, salt)
        );
    }

    function _open(address author, uint256 gameId, bytes32 format, string calldata answer)
        private
        returns (bytes32 commitment)
    {
        if (format == 0) revert ZeroFormat();
        _requireAnswerFits(answer);
        commitment = commitmentOf(author, gameId, format, answer, OPEN_SALT);
        uint64 start = _admit(author, gameId, format, commitment, State.Open);
        emit Recorded(author, gameId, format, commitment, Action.Open, start, answer, OPEN_SALT);
    }

    function _seal(address author, uint256 gameId, bytes32 format, bytes32 commitment) private {
        if (format == 0) revert ZeroFormat();
        if (commitment == 0) revert ZeroCommitment();
        uint64 start = _admit(author, gameId, format, commitment, State.Sealed);
        emit Recorded(author, gameId, format, commitment, Action.Seal, start, "", bytes32(0));
    }

    function _reveal(address author, uint256 gameId, bytes32 format, string calldata answer, bytes32 salt) private {
        _requireAnswerFits(answer);
        if (salt == OPEN_SALT) revert ZeroSalt();
        bytes32 commitment = commitmentOf(author, gameId, format, answer, salt);
        bytes32 key = _entryKey(author, gameId, format, commitment);
        Entry storage entry = s_entries[key];
        if (entry.state != State.Sealed) revert NotSealed(key);
        uint64 start = entry.start;
        if (block.timestamp < start) revert TooEarly(start);
        entry.state = State.Opened;
        emit Recorded(author, gameId, format, commitment, Action.Reveal, start, answer, salt);
    }

    /// @dev Stores a new entry, open or sealed, once its key is free and its game is still ahead.
    function _admit(address author, uint256 gameId, bytes32 format, bytes32 commitment, State state)
        private
        returns (uint64 start)
    {
        bytes32 key = _entryKey(author, gameId, format, commitment);
        if (s_entries[key].state != State.Absent) revert AlreadyRecorded(key);
        start = _startAhead(gameId);
        s_entries[key] = Entry({start: start, state: state});
    }

    /// @dev The start of a game that is verified and has not started; refuses every other game.
    function _startAhead(uint256 gameId) private view returns (uint64 start) {
        try i_games.getGameStatus(gameId) returns (uint8 status) {
            if (status != VERIFIED) revert GameNotVerified(gameId, status);
        } catch {
            revert GameReadFailed(gameId, GameRead.Status);
        }
        try i_games.getGameStart(gameId) returns (uint64 written) {
            start = written;
        } catch {
            revert GameReadFailed(gameId, GameRead.Start);
        }
        if (block.timestamp >= start) revert TooLate(gameId, start);
    }

    function _requireAnswerFits(string calldata answer) private pure {
        uint256 length = bytes(answer).length;
        if (length == 0) revert EmptyAnswer();
        if (length > MAX_ANSWER_BYTES) revert AnswerTooLarge(length);
    }

    /// @dev What an entry is stored under. Its format is in it, so one sealed under a format opens under no other.
    function _entryKey(address author, uint256 gameId, bytes32 format, bytes32 commitment)
        private
        pure
        returns (bytes32)
    {
        return keccak256(abi.encode(author, gameId, format, commitment));
    }
}
