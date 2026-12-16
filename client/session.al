// GM1 session state and durable client data. The interface owns its presentation.
class Session {
    val config: String;
    var status: String = "OFFLINE";
    var notice: String = "";
    var storageWarning: String = "";
    var locked: Bool = false;
    var connection: Int = 0;
    var request: Int = 0;
    var active: String = "";
    var activeId: String = "";
    var activeGroup: String = "";
    var responseMs: Int = 0;
    var retryMs: Int = 0;
    var retryDelay: Int = 1000;
    var lastTick: Int = -1;
    var participant: String = "";
    var displayName: String = "";
    var serverTime: String = "";

    var group: String = "";
    var sessionId: String = "";
    var subscribed: Bool = false;
    var stale: Bool = true;
    var closed: Bool = false;
    var title: String = "";
    var version: String = "0";
    var stateVersion: String = "0";
    var map: String = "";
    var points: String = "";
    var mapDirty: Bool = true;
    var cachedSnapshot: Bool = false;
    var legacySnapshot: Bool = false;
    var members: String = "";
    var membersVersion: String = "";
    var role: String = "";
    var needSync: Bool = false;
    var needMembers: Bool = false;
    var streamHeader: String = "";
    var staged: String = "";
    var ignoreStream: Bool = false;

    var counter: Int = 0;
    var pendingCommand: String = "";
    var pendingBody: String = "";
    var retryPending: Bool = false;
    var canDiscard: Bool = false;
    var lastCommand: String = "";
    var lastOutcome: String = "";
    var lastResult: String = "";

    constructor(config: String) { this.config = config; }
}

fun field(text: String, index: Int): String {
    val result = getField(text, "\t", index);
    if (result.ok) { return result.value; }
    return "";
}
fun row(text: String, index: Int): String {
    val result = getField(text, "\n", index);
    if (result.ok) { return result.value; }
    return "";
}
fun count(text: String, separator: String): Int {
    if (text == "") { return 0; }
    var n = 0;
    while (getField(text, separator, n).ok) { n = n + 1; }
    return n;
}
fun append(table: String, record: String): String {
    if (record == "") { return table; }
    if (table == "") { return record; }
    return table + "\n" + record;
}
fun slice(text: String, separator: String, start: Int, end: Int): String {
    var result = ""; var i = start;
    while (i < end) {
        if (i > start) { result = result + separator; }
        val part = getField(text, separator, i);
        if (part.ok) { result = result + part.value; }
        i = i + 1;
    }
    return result;
}
fun find(table: String, key: String): String {
    var i = 0; val n = count(table, "\n");
    while (i < n) {
        val entry = row(table, i);
        if (field(entry, 0) == key) { return entry; }
        i = i + 1;
    }
    return "";
}
fun setting(state: Session, key: String): String {
    val record = find(state.config, key);
    if (key == "map") { return slice(record, "\t", 1, count(record, "\t")); }
    return field(record, 1);
}
fun number(text: String): Int {
    val n = parseInt(text); if (n.ok) { return n.value; } return -1;
}
fun validPoint(point: String): Bool {
    val id = compareUnsigned(field(point, 0), "0");
    val detection = compareUnsigned(field(point, 1), "0");
    val x = parseInt(field(point, 3)); val y = parseInt(field(point, 4));
    return id.ok && id.value > 0 && detection.ok && detection.value > 0 && x.ok && y.ok &&
        x.value >= -1000000 && x.value <= 1000000 && y.value >= -1000000 && y.value <= 1000000;
}

fun positive(text: String): Bool {
    val n = compareUnsigned(text, "0");
    return n.ok && n.value > 0;
}

fun readStream(command: String): Bool {
    return command == "OPEN_GROUP" || command == "SYNC" || command == "GET_MEMBERS";
}

fun mutationFields(command: String): Int {
    if (command == "CREATE_GROUP") { return 16; }
    if (command == "JOIN_GROUP" || command == "UPDATE_GROUP" || command == "REVOKE_INVITE") { return 4; }
    if (command == "ADD_DETECTION") { return 12; }
    if (command == "CREATE_INVITE" || command == "LEAVE_GROUP" || command == "CLOSE_GROUP") { return 3; }
    return 0;
}

fun operationId(command: String, body: String): String {
    if (command == "CREATE_GROUP") { return field(body, 0); }
    return field(body, 1);
}

fun endpoint(state: Session): String {
    return setting(state, "address") + ":" + setting(state, "port");
}

fun identityKey(state: Session): String {
    return endpoint(state) + "\t" + setting(state, "stable_id");
}

fun journalText(state: Session, group: String, command: String, body: String): String {
    return "TC2\n" + identityKey(state) + "\n" + formatInt(state.counter) + "\n" +
        group + "\n" + command + "\n" + body;
}

fun saveJournal(state: Session, group: String, command: String, body: String): Bool {
    if (state.locked) { return false; }
    if (writeText("client.state", journalText(state, group, command, body)).ok) { return true; }
    state.locked = true;
    state.storageWarning = "Journal write failed. Restart to recover.";
    return false;
}

fun snapshotHeader(state: Session): String {
    var closed = "0";
    if (state.closed) { closed = "1"; }
    return state.group + "\t" + state.sessionId + "\t" + state.stateVersion + "\t" +
        state.version + "\t" + closed + "\t" + state.title + "\t" + state.map;
}

fun saveSnapshot(state: Session) {
    val data = snapshotHeader(state) + "\n\n" + state.points;
    val checksum = sha256(data);
    if (!checksum.ok || !writeText("client.snapshot", "TCS1\n" + identityKey(state) + "\n" +
        checksum.value + "\n\n" + data).ok) {
        state.storageWarning = "Map cache write failed.";
    } else {
        state.cachedSnapshot = true;
        state.storageWarning = "";
        if (state.legacySnapshot) {
            if (writeText("client.map", "").ok) { state.legacySnapshot = false; }
            else { state.storageWarning = "Could not clear previous map cache."; }
        }
    }
}

fun validSnapshotHeader(header: String): Bool {
    return count(header, "\t") == 19 && positive(field(header, 0)) && positive(field(header, 1)) &&
        positive(field(header, 2)) && compareUnsigned(field(header, 3), "0").ok &&
        (field(header, 4) == "0" || field(header, 4) == "1") && field(header, 5) != "" &&
        validateField(field(header, 5), 128).ok;
}

fun installSnapshot(state: Session, header: String, points: String, stale: Bool) {
    state.sessionId = field(header, 1);
    state.stateVersion = field(header, 2);
    state.version = field(header, 3);
    state.closed = field(header, 4) == "1";
    state.title = field(header, 5);
    state.map = slice(header, "\t", 6, 19);
    state.points = points;
    state.stale = stale;
    state.cachedSnapshot = stale;
    state.mapDirty = true;
}

// The UI branch stored CM1 without a session ID or state version. Display it
// as stale and let the next complete server snapshot replace it.
fun loadLegacySnapshot(state: Session) {
    val cache = readText("client.map");
    if (!cache.ok) { return; }
    val envelope = getField(cache.value, "\r", 0);
    val header = getField(cache.value, "\r", 1);
    val points = getField(cache.value, "\r", 2);
    if (!envelope.ok || !header.ok || !points.ok || getField(cache.value, "\r", 3).ok ||
        field(envelope.value, 0) != "CM1" || count(header.value, "\t") != 17 ||
        field(header.value, 0) != state.group) { return; }
    val key = sha256(setting(state, "address") + "\t" + setting(state, "port") + "\t" +
        setting(state, "stable_id") + "\t" + setting(state, "credential"));
    val checksum = sha256(header.value + "\r" + points.value);
    val version = field(header.value, 2);
    val closed = field(header.value, 3);
    if (!key.ok || key.value != field(envelope.value, 1) ||
        !checksum.ok || checksum.value != field(envelope.value, 2) ||
        !compareUnsigned(version, "0").ok || (closed != "0" && closed != "1")) { return; }
    state.title = field(header.value, 1);
    state.version = version;
    state.closed = closed == "1";
    state.map = slice(header.value, "\t", 4, 17);
    state.points = points.value;
    state.stale = true;
    state.cachedSnapshot = true;
    state.legacySnapshot = true;
    state.mapDirty = true;
}

fun loadSession(state: Session) {
    val saved = readText("client.state");
    if (saved.ok) {
        val schema = row(saved.value, 0);
        val owner = row(saved.value, 1);
        val legacy = schema == "TC1" && owner == setting(state, "stable_id");
        val counter = row(saved.value, 2);
        val group = row(saved.value, 3);
        val command = row(saved.value, 4);
        val body = row(saved.value, 5);
        val lines = count(saved.value, "\n");
        state.counter = number(counter);
        if ((!legacy && (schema != "TC2" || owner != identityKey(state))) ||
            state.counter < 0 || formatInt(state.counter) != counter ||
            (group != "" && !positive(group)) ||
            (command == "" && (body != "" || (lines != 6 && !(legacy && lines == 5)))) ||
            (command != "" && (lines != 6 || mutationFields(command) == 0 ||
                (count(body, "\t") != mutationFields(command) &&
                    !(command == "UPDATE_GROUP" && count(body, "\t") == 17)) ||
                state.counter == 0 || operationId(command, body) != counter ||
                (command != "CREATE_GROUP" && !positive(field(body, 0)))))) {
            state.locked = true;
        } else {
            state.group = group;
            state.pendingCommand = command;
            state.pendingBody = body;
            state.retryPending = command != "";
            if (command != "") {
                state.lastCommand = command;
                state.lastOutcome = "UNKNOWN";
                state.lastResult = "Restored operation " + counter + " from journal.";
            }
            if (legacy) { saveJournal(state, group, command, body); }
        }
    } else {
        if (saved.errorCode == 5) { saveJournal(state, "", "", ""); }
        else { state.locked = true; }
    }
    if (state.locked) {
        state.storageWarning = "Journal unreadable or belongs to another server or identity.";
        return;
    }
    if (state.group == "") { return; }
    val cache = readText("client.snapshot");
    if (!cache.ok) {
        if (cache.errorCode == 5) { loadLegacySnapshot(state); }
        return;
    }
    if (row(cache.value, 0) != "TCS1" || row(cache.value, 1) != identityKey(state)) { return; }
    val header = getField(cache.value, "\n\n", 1);
    val points = getField(cache.value, "\n\n", 2);
    if (!header.ok || !points.ok || getField(cache.value, "\n\n", 3).ok ||
        !validSnapshotHeader(header.value) || field(header.value, 0) != state.group) { return; }
    val checksum = sha256(header.value + "\n\n" + points.value);
    if (checksum.ok && checksum.value == row(cache.value, 2)) {
        installSnapshot(state, header.value, points.value, true);
    }
}

fun clearRequest(state: Session) {
    state.active = "";
    state.activeId = "";
    state.activeGroup = "";
    state.responseMs = 0;
    state.streamHeader = "";
    state.staged = "";
    state.ignoreStream = false;
}

fun invalidateStream(state: Session) {
    state.ignoreStream = true;
    state.staged = "";
}

fun markStale(state: Session) {
    if (!state.stale) { state.mapDirty = true; }
    state.stale = true;
}

fun clearGroup(state: Session) {
    state.group = "";
    state.sessionId = "";
    state.subscribed = false;
    state.closed = false;
    state.title = "";
    state.version = "0";
    state.stateVersion = "0";
    state.map = "";
    state.points = "";
    state.cachedSnapshot = false;
    state.mapDirty = true;
    state.members = "";
    state.membersVersion = "";
    state.role = "";
    state.needSync = false;
    state.needMembers = false;
    if (readStream(state.active)) { invalidateStream(state); }
    markStale(state);
}

fun clearSnapshotFile(state: Session) {
    // The pinned ABI provides an atomic rewrite, with no unlink operation.
    val cleared = writeText("client.snapshot", "");
    val legacy = writeText("client.map", "");
    if (!cleared.ok || !legacy.ok) { state.storageWarning = "Could not clear map cache."; }
    if (legacy.ok) { state.legacySnapshot = false; }
}

fun loseAccess(state: Session) {
    clearGroup(state);
    clearSnapshotFile(state);
    saveJournal(state, "", state.pendingCommand, state.pendingBody);
    state.notice = "Group access ended.";
}

fun closeTransport(state: Session) {
    val key = state.connection;
    state.connection = 0;
    state.participant = "";
    state.displayName = "";
    state.serverTime = "";
    state.subscribed = false;
    state.members = "";
    state.membersVersion = "";
    state.role = "";
    state.needSync = false;
    state.needMembers = false;
    markStale(state);
    clearRequest(state);
    if (key > 0) {
        val c = connectionByKey(key);
        if (c.ok) { closeConnection(c.value); }
    }
}

fun scheduleReconnect(state: Session, message: String) {
    if (state.lastOutcome == "PENDING" && state.pendingCommand != "") {
        state.lastCommand = state.active;
        state.lastOutcome = "UNKNOWN";
        state.lastResult = message;
    }
    closeTransport(state);
    state.status = "WAIT_RECONNECT";
    state.notice = message;
    state.retryPending = state.pendingCommand != "" && (state.retryPending || !state.canDiscard);
    state.retryMs = state.retryDelay;
    if (state.retryDelay < 16000) { state.retryDelay = state.retryDelay * 2; }
    else { state.retryDelay = 30000; }
}

fun protocolError(state: Session) {
    scheduleReconnect(state, "Invalid GM1 response.");
}

fun sendRequest(state: Session, command: String, body: String): Bool {
    if (state.locked || state.active != "" || state.connection == 0) { return false; }
    if (state.request >= 4000) {
        scheduleReconnect(state, "Reconnecting before the GM1 request limit.");
        return false;
    }
    val c = connectionByKey(state.connection);
    if (!c.ok) { scheduleReconnect(state, "Connection lost."); return false; }
    state.request = state.request + 1;
    clearRequest(state);
    state.activeId = formatInt(state.request);
    state.active = command;
    if (readStream(command)) { state.activeGroup = body; }
    state.responseMs = 15000;
    val result = sendText(c.value, "GM1\tREQ\t" + state.activeId + "\t" + command + "\n" + body);
    if (!result.ok) { scheduleReconnect(state, "Send failed. Connection lost."); return false; }
    return true;
}

fun connectSession(state: Session) {
    if (state.locked) { return; }
    if (state.active != "" && state.active == state.pendingCommand) {
        state.lastOutcome = "UNKNOWN";
        state.lastResult = "Connection replaced before ACK.";
    }
    closeTransport(state);
    state.retryPending = state.pendingCommand != "" && (state.retryPending || !state.canDiscard);
    state.status = "CONNECTING";
    val port = number(setting(state, "port"));
    if (port < 1 || port > 65535) {
        state.status = "OFFLINE";
        state.notice = "Invalid port in client.conf.";
        return;
    }
    val opened = connect(setting(state, "address"), port);
    if (!opened.ok) { scheduleReconnect(state, "Connection failed: " + opened.errorMessage); return; }
    val key = connectionKey(opened.value);
    if (!key.ok) {
        closeConnection(opened.value);
        scheduleReconnect(state, "Connection resource error.");
        return;
    }
    state.connection = key.value;
    state.request = 0;
    state.status = "AUTHENTICATING";
    sendRequest(state, "HELLO", setting(state, "stable_id") + "\t" + setting(state, "credential") + "\t" + setting(state, "display_name"));
}

// Monotonic milliseconds in 0..2147483647, wrapping to zero. Call serially
// with other session inputs. The first call establishes the clock baseline.
fun tickSession(state: Session, nowMs: Int) {
    if (nowMs < 0) { return; }
    val previous = state.lastTick;
    state.lastTick = nowMs;
    if (previous < 0 || state.locked) { return; }
    var elapsed = nowMs - previous;
    if (elapsed < 0) { elapsed = 2147483647 - previous + nowMs + 1; }
    if (state.active != "") {
        if (elapsed >= state.responseMs) { scheduleReconnect(state, "GM1 response timed out."); }
        else { state.responseMs = state.responseMs - elapsed; }
    } else {
        if (state.status == "WAIT_RECONNECT") {
            if (elapsed >= state.retryMs) { connectSession(state); }
            else { state.retryMs = state.retryMs - elapsed; }
        }
    }
}

fun sendPending(state: Session) {
    // From this point onward only this attempt's correlated NOT_SAVED can allow discard.
    state.canDiscard = false;
    state.retryPending = false;
    state.lastCommand = state.pendingCommand;
    state.lastOutcome = "PENDING";
    state.lastResult = operationId(state.pendingCommand, state.pendingBody);
    sendRequest(state, state.pendingCommand, state.pendingBody);
}

fun pump(state: Session) {
    if (state.status != "ONLINE" || state.active != "" || state.locked) { return; }
    if (state.group != "" && !state.subscribed) {
        state.needSync = false;
        sendRequest(state, "OPEN_GROUP", state.group);
        return;
    }
    if (state.needSync && state.subscribed) {
        state.needSync = false;
        sendRequest(state, "SYNC", state.group);
        return;
    }
    if (state.pendingCommand != "" && state.retryPending) {
        sendPending(state);
        return;
    }
    if (state.needMembers && state.subscribed) {
        state.needMembers = false;
        sendRequest(state, "GET_MEMBERS", state.group);
        return;
    }
    state.retryDelay = 1000;
}

fun retryOperation(state: Session) {
    if (state.pendingCommand == "") { state.notice = "No pending operation."; return; }
    if (state.active == state.pendingCommand) { return; }
    state.retryPending = true;
    if (state.status == "WAIT_RECONNECT") { connectSession(state); }
    else { pump(state); }
}

fun discardOperation(state: Session) {
    if (!state.canDiscard || state.active != "" || state.pendingCommand == "") {
        state.notice = "Discard requires NOT_SAVED for the last attempt.";
        return;
    }
    if (!saveJournal(state, state.group, "", "")) { return; }
    state.pendingCommand = "";
    state.pendingBody = "";
    state.canDiscard = false;
    state.retryPending = false;
    state.notice = "Rejected operation discarded.";
    pump(state);
}

fun openGroup(state: Session, group: String) {
    if (!positive(group) || state.active != "" || state.pendingCommand != "" || state.locked) { return; }
    if (group != state.group) {
        if (!saveJournal(state, group, "", "")) { return; }
        clearGroup(state);
        state.group = group;
    } else {
        state.needSync = true;
        markStale(state);
    }
    pump(state);
}

fun synchronize(state: Session) {
    if (state.group == "") { return; }
    state.needSync = true;
    markStale(state);
    pump(state);
}

fun refreshMembers(state: Session) {
    if (state.group == "") { return; }
    state.needMembers = true;
    pump(state);
}

fun mutate(state: Session, command: String, prefix: String, suffix: String): Bool {
    if (state.status != "ONLINE" || state.active != "" || state.pendingCommand != "" || state.locked) {
        state.notice = "Connect and wait for the pending request or operation.";
        return false;
    }
    if (state.counter >= 2147483647) {
        state.notice = "Operation counter exhausted. Provision a new identity.";
        return false;
    }
    val next = state.counter + 1;
    val body = prefix + formatInt(next) + suffix;
    if (mutationFields(command) == 0 || count(body, "\n") != 1 || utf8Size(body).value > 4000) { return false; }
    state.counter = next;
    if (!saveJournal(state, state.group, command, body)) { return false; }
    state.pendingCommand = command;
    state.pendingBody = body;
    sendPending(state);
    return true;
}

fun validMember(member: String): Bool {
    val role = field(member, 2);
    val left = field(member, 4);
    return count(member, "\t") == 5 && positive(field(member, 0)) &&
        field(member, 1) != "" && validateField(field(member, 1), 128).ok &&
        (role == "1" || role == "2") && compareUnsigned(field(member, 3), "0").ok &&
        (left == "" || (compareUnsigned(left, field(member, 3)).ok &&
            compareUnsigned(left, field(member, 3)).value >= 0));
}

fun receiveStream(state: Session, body: String) {
    val header = row(body, 0);
    val phase = field(header, 0);
    val command = state.active;
    val isMembers = command == "GET_MEMBERS";
    if (field(header, 1) != state.activeId || field(header, 2) != state.activeGroup) {
        protocolError(state);
        return;
    }
    if (phase == "ABORT") {
        if (count(header, "\t") != 4 || body != header) { protocolError(state); return; }
        clearRequest(state);
        if (field(header, 3) == "version_conflict") {
            if (isMembers) { state.needMembers = state.group != ""; }
            else { state.needSync = state.subscribed; }
            pump(state);
        } else {
            scheduleReconnect(state, "GM1 stream aborted: " + field(header, 3));
        }
        return;
    }
    if (phase == "BEGIN") {
        var valid = count(header, "\t") == 4 && positive(field(header, 3));
        if (!isMembers) {
            valid = count(header, "\t") == 21 && validSnapshotHeader(slice(header, "\t", 2, 21));
        }
        if (!valid || body != header) { protocolError(state); return; }
        state.streamHeader = header;
        state.staged = "";
        state.responseMs = 15000;
        return;
    }
    if (state.streamHeader == "") { protocolError(state); return; }
    if (phase == "PAGE") {
        var amountIndex = 5;
        if (isMembers) { amountIndex = 3; }
        val amount = number(field(header, amountIndex));
        if (count(header, "\t") != amountIndex + 1 || amount < 0 || amount > 32 ||
            count(body, "\n") != amount + 1 ||
            (!isMembers && (field(header, 3) != field(state.streamHeader, 4) ||
                field(header, 4) != field(state.streamHeader, 5)))) {
            protocolError(state);
            return;
        }
        if (!state.ignoreStream) {
            var i = 1;
            var page = "";
            while (i <= amount) {
                val record = row(body, i);
                if ((isMembers && !validMember(record)) ||
                    (!isMembers && (count(record, "\t") != 5 || !validPoint(record)))) {
                    protocolError(state);
                    return;
                }
                page = append(page, record);
                i = i + 1;
            }
            // Reserve room for metadata in the persistent snapshot's 1 MiB string.
            if (utf8Size(state.staged).value + utf8Size(page).value > 1047550) {
                scheduleReconnect(state, "GM1 stream exceeds client capacity.");
                return;
            }
            state.staged = append(state.staged, page);
        }
        state.responseMs = 15000;
        return;
    }
    var versionIndex = 5;
    if (isMembers) { versionIndex = 3; }
    if (phase != "END" || count(header, "\t") != 4 || body != header ||
        field(header, 3) != field(state.streamHeader, versionIndex)) {
        protocolError(state);
        return;
    }
    if (!state.ignoreStream) {
        if (isMembers) {
            val self = find(state.staged, state.participant);
            if (self == "" || field(self, 4) != "") {
                loseAccess(state);
            } else {
                state.members = state.staged;
                state.membersVersion = field(header, 3);
                state.role = field(self, 2);
                // Membership carries its own version. It cannot certify map metadata.
            }
        } else {
            installSnapshot(state, slice(state.streamHeader, "\t", 2, 21), state.staged, false);
            state.subscribed = true;
            state.needMembers = true;
            saveSnapshot(state);
        }
    } else {
        if (command == "OPEN_GROUP" && state.group != "") { state.subscribed = true; }
    }
    clearRequest(state);
    pump(state);
}

fun accessError(code: String): Bool {
    return code == "membership_inactive" || code == "group_not_found";
}

fun receiveError(state: Session, command: String, body: String) {
    val code = field(body, 0);
    val outcome = field(body, 1);
    val group = state.activeGroup;
    val mutation = command == state.pendingCommand && command != "";
    if (count(body, "\t") != 3 || count(body, "\n") != 1 || code == "" ||
        (mutation && outcome != "NOT_SAVED" && outcome != "UNKNOWN") ||
        (!mutation && outcome != "NA")) {
        protocolError(state);
        return;
    }
    clearRequest(state);
    state.notice = code + " / " + outcome;
    if (mutation) {
        state.lastCommand = command;
        state.lastOutcome = outcome;
        state.lastResult = body;
        state.canDiscard = outcome == "NOT_SAVED";
        if (state.group != "" && field(state.pendingBody, 0) == state.group &&
            command != "CREATE_GROUP" && command != "JOIN_GROUP") {
            if (accessError(code)) { loseAccess(state); }
            if (code == "group_closed") {
                state.closed = true;
                state.cachedSnapshot = false;
                state.mapDirty = true;
            }
            if (code == "version_conflict") {
                state.needSync = true;
                markStale(state);
            }
        }
        if (outcome == "UNKNOWN") { scheduleReconnect(state, "Operation outcome unknown. Retrying after reconnect."); }
        else { pump(state); }
        return;
    }
    if (command == "HELLO") {
        if (code == "storage_error" || code == "server_busy") { scheduleReconnect(state, state.notice); }
        else {
            closeTransport(state);
            state.status = "AUTH_FAILED";
            if (code == "unauthenticated" && state.group != "") { loseAccess(state); }
        }
        return;
    }
    if (group == state.group && (accessError(code) || (code == "forbidden" && command != "SYNC"))) {
        loseAccess(state);
        pump(state);
        return;
    }
    // A read error leaves the previous complete data available as stale.
    scheduleReconnect(state, state.notice);
}

fun receiveAck(state: Session, command: String, body: String) {
    var expected = 6;
    if (command == "UPDATE_GROUP") { expected = 5; }
    if (command == "CREATE_INVITE" || command == "ADD_DETECTION" || command == "LEAVE_GROUP") { expected = 7; }
    if (command == "JOIN_GROUP") { expected = 9; }
    val group = field(body, 0);
    var replayIndex = expected - 1;
    if (command == "CREATE_INVITE") { replayIndex = 5; }
    val replay = field(body, replayIndex);
    if (count(body, "\n") != 1 || count(body, "\t") != expected || !positive(group) ||
        (command != "CREATE_GROUP" && group != field(state.pendingBody, 0)) ||
        field(body, 1) != operationId(command, state.pendingBody) ||
        !positive(field(body, replayIndex - 2)) ||
        !compareUnsigned(field(body, replayIndex - 1), "0").ok ||
        (replay != "0" && replay != "1")) {
        protocolError(state);
        return;
    }
    clearRequest(state);
    state.lastCommand = command;
    state.lastOutcome = "ACK";
    state.lastResult = body;
    state.notice = "Saved: " + command;
    var selected = state.group;
    if (command == "CREATE_GROUP" || command == "JOIN_GROUP") {
        selected = group;
        // A replayed join alone does not prove that the membership still exists.
        clearGroup(state);
        state.group = selected;
    }
    if (command == "LEAVE_GROUP" && group == state.group) {
        if (replay == "0") {
            selected = "";
            clearGroup(state);
            clearSnapshotFile(state);
        } else {
            // A historical ACK can coexist with a later rejoin. Verify access again.
            state.subscribed = false;
            markStale(state);
        }
    }
    if (command == "CLOSE_GROUP" && group == state.group) {
        state.closed = true;
        state.cachedSnapshot = false;
        state.mapDirty = true;
    }
    if (!saveJournal(state, selected, "", "")) { return; }
    state.pendingCommand = "";
    state.pendingBody = "";
    state.canDiscard = false;
    state.retryPending = false;
    pump(state);
}

fun knownGap(before: String, after: String): Bool {
    val a = parseInt(before);
    val b = parseInt(after);
    return a.ok && b.ok && b.value - a.value > 1;
}

fun advanceStateVersion(state: Session, version: String) {
    val order = compareUnsigned(version, state.stateVersion);
    if (order.ok && order.value > 0) {
        // Beyond Int range, refresh conservatively since the event carries
        // no previous state version. The map has a separate version chain.
        if (knownGap(state.stateVersion, version) || !parseInt(version).ok) {
            state.needSync = true;
            state.needMembers = true;
            markStale(state);
        }
        state.stateVersion = version;
    }
}

fun receiveEvent(state: Session, command: String, body: String) {
    if (state.group == "" || field(body, 0) != state.group) { return; }
    val fields = count(body, "\t");
    if (count(body, "\n") != 1) { protocolError(state); return; }
    if (command == "RESYNC_REQUIRED") {
        if (fields != 1) { protocolError(state); return; }
        if (state.active == "OPEN_GROUP" || state.active == "SYNC") { invalidateStream(state); }
        synchronize(state);
        return;
    }
    var versionIndex = 1;
    if (command == "POINT_ADDED") { versionIndex = 3; }
    if (command == "MAP_RESET") { versionIndex = 2; }
    val version = field(body, versionIndex);
    val stateOrder = compareUnsigned(version, state.stateVersion);
    if (!stateOrder.ok) { protocolError(state); return; }
    if (command == "GROUP_ACCESS_ENDED") {
        if (fields != 3) { protocolError(state); return; }
        if (stateOrder.value >= 0) { loseAccess(state); pump(state); }
        return;
    }
    if (command == "GROUP_CLOSED") {
        if (fields != 2) { protocolError(state); return; }
        if (stateOrder.value >= 0) {
            state.closed = true;
            state.cachedSnapshot = false;
            state.mapDirty = true;
            advanceStateVersion(state, version);
        }
    }
    if (command == "MEMBERS_CHANGED") {
        if (fields != 2) { protocolError(state); return; }
        if (state.membersVersion == "" || compareUnsigned(version, state.membersVersion).value > 0) {
            state.needMembers = true;
        }
        advanceStateVersion(state, version);
    }
    if (command == "GROUP_CHANGED") {
        if (fields != 3 || field(body, 2) == "" || !validateField(field(body, 2), 128).ok) {
            protocolError(state);
            return;
        }
        if (stateOrder.value >= 0) {
            state.title = field(body, 2);
            state.cachedSnapshot = false;
            advanceStateVersion(state, version);
        }
    }
    if (command == "MAP_RESET" || command == "POINT_ADDED") {
        var mapIndex = 2;
        if (command == "MAP_RESET") { mapIndex = 1; }
        val order = compareUnsigned(field(body, mapIndex), state.version);
        if (!order.ok) { protocolError(state); return; }
        if (command == "MAP_RESET") {
            if (fields != 3) { protocolError(state); return; }
            if (order.value > 0) {
                advanceStateVersion(state, version);
                if (state.active == "OPEN_GROUP" || state.active == "SYNC") { invalidateStream(state); }
                synchronize(state);
            }
            return;
        }
        if (fields != 9 || !compareUnsigned(field(body, 1), "0").ok) { protocolError(state); return; }
        if (order.value > 0 && state.subscribed && !state.stale) {
            val point = slice(body, "\t", 4, 9);
            if (!validPoint(point)) { protocolError(state); return; }
            if (field(body, 1) != state.version || knownGap(state.version, field(body, 2)) ||
                utf8Size(state.points).value + utf8Size(point).value > 1047550) {
                synchronize(state);
                return;
            }
            state.points = append(state.points, point);
            state.version = field(body, 2);
            state.cachedSnapshot = false;
            state.mapDirty = true;
            advanceStateVersion(state, version);
        }
    }
    pump(state);
}

fun receiveSession(state: Session, text: String) {
    val header = row(text, 0);
    val command = field(header, 3);
    val lines = count(text, "\n");
    if (lines < 2 || field(header, 0) != "GM1") { protocolError(state); return; }
    val body = slice(text, "\n", 1, lines);
    if (count(header, "\t") == 4 && field(header, 1) == "EVT" && field(header, 2) == "0") {
        receiveEvent(state, command, body);
        return;
    }
    if (count(header, "\t") != 5 || field(header, 1) != "RES" || state.active == "" ||
        field(header, 2) != state.activeId || command != state.active) {
        protocolError(state);
        return;
    }
    val status = field(header, 4);
    if (status == "ERR") { receiveError(state, command, body); return; }
    if (status != "OK") { protocolError(state); return; }
    if (readStream(command)) { receiveStream(state, body); return; }
    if (command == "HELLO") {
        if (lines != 2 || count(body, "\t") != 4 || !positive(field(body, 0)) ||
            field(body, 2) != "GM1" || !compareUnsigned(field(body, 3), "0").ok) {
            protocolError(state);
            return;
        }
        clearRequest(state);
        state.participant = field(body, 0);
        state.displayName = field(body, 1);
        state.serverTime = field(body, 3);
        state.status = "ONLINE";
        state.notice = "Connected.";
        pump(state);
        return;
    }
    if (command == state.pendingCommand) { receiveAck(state, command, body); return; }
    protocolError(state);
}

fun createGroup(state: Session, text: String) {
    if (text == "" || !validateField(text, 128).ok) {
        state.notice = "Enter a valid group name (up to 128 bytes)."; return;
    }
    val map = setting(state, "map");
    if (count(map, "\t") != 13) { state.notice = "Check the map settings in client.conf."; return; }
    val time = unixTimeMs();
    if (!time.ok) { state.notice = "Device time unavailable."; return; }
    mutate(state, "CREATE_GROUP", "", "\t" + time.value + "\t" + text + "\t" + map);
}

fun timedMutation(state: Session, command: String, suffix: String) {
    if (!state.subscribed || state.stale || state.closed) {
        state.notice = "Open a writable group first.";
        return;
    }
    val time = unixTimeMs();
    if (!time.ok) { state.notice = "Device time unavailable."; return; }
    mutate(state, command, state.group + "\t", "\t" + time.value + suffix);
}
fun saveDetection(state: Session, x: Int, y: Int, azimuth: Int, distance: Int, captured: String) {
    if (!state.subscribed || state.stale || state.closed) {
        state.notice = "Open a writable group first.";
        return;
    }
    if (!compareUnsigned(captured, "0").ok) {
        state.notice = "Invalid capture time.";
        return;
    }
    if (x < -1000000 || x > 1000000 || y < -1000000 || y > 1000000 ||
        azimuth < 0 || azimuth > 35999 || distance < 0 || distance > 1000000) {
        state.notice = "Measurement out of range."; return;
    }
    mutate(state, "ADD_DETECTION", state.group + "\t", "\t" + field(state.map, 2) + "\t" + captured + "\t\t" +
        formatInt(x) + "\t" + formatInt(y) + "\t" + formatInt(azimuth) + "\t" + formatInt(distance) + "\t\t");
}

fun joinGroup(state: Session, invitation: String) {
    if (count(invitation, ":") != 5 || getField(invitation, ":", 0).value != "gonmap1") {
        state.notice = "Enter the complete gonmap1: invitation."; return;
    }
    if (getField(invitation, ":", 1).value != setting(state, "address") ||
        getField(invitation, ":", 2).value != setting(state, "port")) {
        state.notice = "This invitation belongs to a different server."; return;
    }
    val group = getField(invitation, ":", 3).value;
    val code = getField(invitation, ":", 4).value;
    if (!positive(group) || !validateHex(code, 32).ok || utf8Size(code).value != 64) {
        state.notice = "Invalid invitation.";
        return;
    }
    val time = unixTimeMs();
    if (!time.ok) { state.notice = "Device time unavailable."; return; }
    mutate(state, "JOIN_GROUP", group + "\t", "\t" + time.value + "\t" + code);
}

fun renameGroup(state: Session, name: String) {
    if (state.subscribed && !state.stale && !state.closed && name != "" && validateField(name, 128).ok) {
        mutate(state, "UPDATE_GROUP", state.group + "\t", "\t" + state.stateVersion + "\t" + name);
    }
}

fun revokeInvite(state: Session, id: String) {
    if (state.subscribed && !state.stale && !state.closed && positive(id)) {
        timedMutation(state, "REVOKE_INVITE", "\t" + id);
    }
}
