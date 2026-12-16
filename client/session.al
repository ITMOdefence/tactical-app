// GM1 over GVM framed TCP and the durable journal for pending operations.
class AppState {
    val window: WindowRef;
    val view: ClientView;
    val config: String;
    var connection: Int = 0;
    var authenticated: Bool = false;
    var participantId: String = "";
    var ready: Bool = false;
    var closed: Bool = false;
    var group: String = "";
    var version: String = "0";
    var stateVersion: String = "0";
    var points: String = "";
    var map: String = "";
    var title: String = "";
    var pending: String = "";
    var counter: Int = 0;
    var request: Int = 0;
    var active: String = "";
    var activeId: String = "";
    var snapshot: String = "";
    var staged: String = "";
    var members: String = "";
    var needMembers: Bool = false;
    var needSync: Bool = false;
    var locked: Bool = false;
    var editing: Bool = false;
    var rejected: Bool = false;
    var failedCommand: String = "";
    constructor(window: WindowRef, config: String) {
        this.window = window; this.config = config;
        this.view = ClientView();
    }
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
fun replace(table: String, key: String, record: String): String {
    var result = ""; var i = 0; val n = count(table, "\n");
    while (i < n) {
        val entry = row(table, i);
        if (field(entry, 0) == key) { result = append(result, record); }
        else { result = append(result, entry); }
        i = i + 1;
    }
    return result;
}
fun setField(text: String, index: Int, value: String): String {
    var result = ""; var i = 0; val n = count(text, "\t");
    while (i < n) {
        if (i > 0) { result = result + "\t"; }
        if (i == index) { result = result + value; }
        else { result = result + field(text, i); }
        i = i + 1;
    }
    return result;
}
fun setting(state: AppState, key: String): String {
    val record = find(state.config, key);
    if (key == "map") { return slice(record, "\t", 1, count(record, "\t")); }
    return field(record, 1);
}
fun number(text: String): Int {
    val n = parseInt(text); if (n.ok) { return n.value; } return -1;
}

fun restoreJournal(state: AppState) {
    val saved = readText("client.state");
    if (saved.ok) {
        state.counter = number(row(saved.value, 2)); state.group = row(saved.value, 3);
        state.pending = slice(saved.value, "\n", 4, count(saved.value, "\n"));
        if (row(saved.value, 0) != "TC1" || row(saved.value, 1) != setting(state, "stable_id") ||
            state.counter < 0 || formatInt(state.counter) != row(saved.value, 2) || count(saved.value, "\n") < 5 ||
            (state.pending != "" && count(state.pending, "\n") != 2)) { state.locked = true; }
        if (state.pending != "") {
            var opIndex = 1; if (row(state.pending, 0) == "CREATE_GROUP") { opIndex = 0; }
            if (field(row(state.pending, 1), opIndex) != formatInt(state.counter) || state.counter == 0) {
                state.locked = true;
            }
        }
    } else {
        // CORE_NOT_FOUND is the only acceptable first-run read failure.
        if (saved.errorCode != 5) { state.locked = true; }
        else { persist(state); }
    }
}

// One identity owns one durable journal. Never send a mutation before writeText succeeds.
// Journal: counter, saved group, command (one TAB-separated line), exact body.
fun persist(state: AppState): Bool {
    val text = "TC1\n" + setting(state, "stable_id") + "\n" + formatInt(state.counter) + "\n" + state.group + "\n" + state.pending;
    val saved = writeText("client.state", text);
    if (!saved.ok) {
        state.locked = true;
        show(state, "Journal write failed. Restart to recover; sending is blocked.");
        return false;
    }
    return true;
}
fun disconnect(state: AppState) {
    val key = state.connection;
    state.connection = 0; state.authenticated = false; state.ready = false;
    state.participantId = ""; clearMembers(state);
    state.active = ""; state.activeId = ""; state.snapshot = ""; state.staged = "";
    if (key > 0) {
        val c = connectionByKey(key); if (c.ok) { closeConnection(c.value); }
    }
    cancelPointPreview(state);
}
fun send(state: AppState, command: String, body: String): Bool {
    if (state.locked || state.active != "" || state.connection == 0) { return false; }
    // Proactively reconnect before the server's 4096-request limit.
    if (state.request >= 4000) {
        disconnect(state); show(state, "Connection request limit. Reconnect."); return false;
    }
    val c = connectionByKey(state.connection);
    if (!c.ok) {
        disconnect(state); show(state, "Connection no longer available. Reconnect."); return false;
    }
    state.request = state.request + 1;
    state.activeId = formatInt(state.request); state.active = command;
    if (command == "ADD_DETECTION") {
        state.rejected = false;
        state.view.pointOutcome = "";
    }
    if (command == "SYNC") { state.view.mapStale = true; }
    showAccessProgress(state);
    val result = sendText(c.value, "GM1\tREQ\t" + state.activeId + "\t" + command + "\n" + body);
    if (!result.ok) { disconnect(state); show(state, "Connection lost. Pending operation retained."); return false; }
    return true;
}
fun pump(state: AppState) {
    if (!state.authenticated || state.active != "" || state.locked || state.editing) { return; }
    if (state.group != "" && (!state.ready || state.needSync)) {
        var command = "SYNC"; if (!state.ready) { command = "OPEN_GROUP"; }
        state.needSync = false; send(state, command, state.group); return;
    }
    if (state.pending != "") {
        send(state, row(state.pending, 0), row(state.pending, 1)); return;
    }
    if (state.ready && state.needMembers) { requestMembers(state); }
}
fun mutate(state: AppState, command: String, prefix: String, suffix: String): Bool {
    if (!state.authenticated || state.active != "" || state.pending != "" || state.locked) {
        show(state, "Wait for reply or retry the pending operation."); return false;
    }
    if (state.counter >= 2147483647) {
        show(state, "Operation counter exhausted. Provision a new installation identity."); return false;
    }
    state.editing = true;
    state.counter = state.counter + 1;
    state.pending = command + "\n" + prefix + formatInt(state.counter) + suffix;
    if (command == "ADD_DETECTION") {
        state.view.pointOutcome = "";
        displayPage(state);
    }
    if (!persist(state)) { state.editing = false; return false; }
    state.editing = false; state.rejected = false;
    return send(state, command, row(state.pending, 1));
}
fun timedMutation(state: AppState, command: String, suffix: String) {
    val time = unixTimeMs();
    if (!time.ok) { show(state, "Device time unavailable."); return; }
    mutate(state, command, state.group + "\t", "\t" + time.value + suffix);
}
fun connectServer(state: AppState) {
    if (state.locked) { return; }
    disconnect(state);
    val port = number(setting(state, "port"));
    if (port < 1 || port > 65535) { show(state, "Invalid port in client.conf."); return; }
    val address = setting(state, "address");
    show(state, "Connecting to " + address + ":" + formatInt(port) + "...");
    val opened = connect(address, port);
    if (!opened.ok) { show(state, "Connection failed: " + opened.errorMessage); return; }
    val key = connectionKey(opened.value);
    if (!key.ok) { closeConnection(opened.value); show(state, "Connection resource error."); return; }
    state.connection = key.value; state.request = 0;
    send(state, "HELLO", setting(state, "stable_id") + "\t" + setting(state, "credential") + "\t" + setting(state, "display_name"));
}
fun protocolError(state: AppState) {
    disconnect(state); show(state, "Invalid server response. Reconnect.");
}

fun changeSelectedGroup(state: AppState, group: String) {
    state.group = group; state.ready = false; state.closed = false;
    state.title = ""; state.points = ""; state.map = "";
    state.version = "0"; state.stateVersion = "0"; state.needSync = false;
    state.view.savedSnapshot = false; state.view.mapStale = false;
    state.view.output = ""; state.view.page = 0;
    state.view.previewGroup = ""; state.view.pointOutcome = "";
    clearMembers(state);
}

fun loseGroupAccess(state: AppState, message: String) {
    changeSelectedGroup(state, "");
    state.editing = true;
    val saved = persist(state);
    forgetMapSnapshot(state);
    state.editing = false;
    if (saved) { showGroupEntry(state, message); }
    else { resetMapPage(state); displayPage(state); }
}

fun selectGroup(state: AppState, group: String) {
    if (state.group == group) { synchronizeGroup(state); return; }
    changeSelectedGroup(state, group);
    resetMapPage(state);
    state.editing = true; val saved = persist(state); state.editing = false;
    if (saved && !state.authenticated) { show(state, "Connect to open the selected group."); }
    pump(state);
}

fun createGroup(state: AppState, text: String) {
    if (text == "" || !validateField(text, 128).ok) {
        show(state, "Enter a valid group name (up to 128 bytes)."); return;
    }
    val map = setting(state, "map");
    if (count(map, "\t") != 13) { show(state, "Check the map settings in client.conf."); return; }
    val time = unixTimeMs();
    if (!time.ok) { show(state, "Device time unavailable."); return; }
    mutate(state, "CREATE_GROUP", "", "\t" + time.value + "\t" + text + "\t" + map);
}

fun joinGroup(state: AppState, invite: String) {
    if (count(invite, ":") != 5 || getField(invite, ":", 0).value != "gonmap1") {
        show(state, "Enter the complete gonmap1: invitation."); return;
    }
    if (getField(invite, ":", 1).value != setting(state, "address") ||
        getField(invite, ":", 2).value != setting(state, "port")) {
        show(state, "This invitation belongs to a different server."); return;
    }
    val group = getField(invite, ":", 3); val code = getField(invite, ":", 4);
    if (!group.ok || !code.ok || !compareUnsigned(group.value, "1").ok ||
        compareUnsigned(group.value, "1").value < 0 ||
        !validateHex(code.value, 32).ok || utf8Size(code.value).value != 64) {
        show(state, "Invalid invitation."); return;
    }
    val time = unixTimeMs();
    if (!time.ok) { show(state, "Device time unavailable."); return; }
    mutate(state, "JOIN_GROUP", group.value + "\t", "\t" + time.value + "\t" + code.value);
}

fun renameGroup(state: AppState, name: String) {
    if (!allowGroupAction(state, "UPDATE_GROUP")) { return; }
    if (name == "" || !validateField(name, 128).ok) {
        show(state, "Enter a new group name (up to 128 bytes)."); return;
    }
    mutate(state, "UPDATE_GROUP", state.group + "\t", "\t" + state.stateVersion + "\t" + name);
}

fun revokeInvite(state: AppState, id: String) {
    if (!allowGroupAction(state, "REVOKE_INVITE")) { return; }
    val valid = compareUnsigned(id, "0");
    if (!valid.ok || valid.value <= 0) { show(state, "Enter the invitation ID."); return; }
    timedMutation(state, "REVOKE_INVITE", "\t" + id);
}

fun discardRejectedOperation(state: AppState) {
    if (row(state.pending, 0) == "ADD_DETECTION") { state.view.pointOutcome = ""; }
    state.editing = true; state.pending = ""; persist(state); state.editing = false;
    state.rejected = false; show(state, "Rejected operation discarded.");
}

fun retryPendingOperation(state: AppState) {
    if (state.failedCommand == "OPEN_GROUP" && state.pending != "" && state.authenticated) {
        send(state, row(state.pending, 0), row(state.pending, 1)); return;
    }
    pump(state);
}

fun synchronizeGroup(state: AppState) {
    if (state.group == "") { show(state, "Create or join a group first."); return; }
    state.view.mapStale = true;
    state.needSync = true;
    pump(state);
    displayPage(state);
}

fun clearMembers(state: AppState) {
    state.members = "";
    state.needMembers = false;
}

fun currentGroupRole(state: AppState): String {
    if (!state.authenticated || !state.ready || state.participantId == "") { return ""; }
    val member = find(state.members, state.participantId);
    if (field(member, 4) != "") { return ""; }
    return field(member, 2);
}

fun allowGroupAction(state: AppState, command: String): Bool {
    if (!state.authenticated || !state.ready) { show(state, "Open a group first."); return false; }
    if (state.active != "" || state.editing) { show(state, "Wait for the current request."); return false; }
    if (state.locked) { show(state, "Journal unavailable. Restart to recover."); return false; }
    if (state.closed) { show(state, "Group is closed. Map is read only."); return false; }
    val role = currentGroupRole(state);
    if (role == "") { show(state, "Role unavailable. Open Members to reload."); return false; }
    if (command == "LEAVE_GROUP") {
        if (role == "2") { return true; }
        show(state, "The owner can close the group."); return false;
    }
    if (role == "1") { return true; }
    show(state, "This action is available to the group owner."); return false;
}

fun requestMembers(state: AppState) {
    state.needMembers = false;
    send(state, "GET_MEMBERS", state.group);
}

fun runGroupCommand(state: AppState, command: String) {
    if (allowGroupAction(state, command)) { timedMutation(state, command, ""); }
}

fun saveDetection(state: AppState, x: Int, y: Int, azimuth: Int, distance: Int, captured: String) {
    if (!state.ready || state.closed) { show(state, "An open, writable group is required."); return; }
    if (x < -1000000 || x > 1000000 || y < -1000000 || y > 1000000 ||
        azimuth < 0 || azimuth > 35999 || distance < 0 || distance > 1000000) {
        show(state, "Measurement out of range."); return;
    }
    mutate(state, "ADD_DETECTION", state.group + "\t", "\t" + field(state.map, 2) + "\t" + captured + "\t\t" +
        formatInt(x) + "\t" + formatInt(y) + "\t" + formatInt(azimuth) + "\t" + formatInt(distance) + "\t\t");
}

fun validPoint(point: String): Bool {
    val id = compareUnsigned(field(point, 0), "0");
    val detection = compareUnsigned(field(point, 1), "0");
    val x = parseInt(field(point, 3)); val y = parseInt(field(point, 4));
    return id.ok && id.value > 0 && detection.ok && detection.value > 0 && x.ok && y.ok &&
        x.value >= -1000000 && x.value <= 1000000 && y.value >= -1000000 && y.value <= 1000000;
}

fun stream(state: AppState, body: String) {
    val header = row(body, 0); val phase = field(header, 0);
    if (field(header, 1) != state.activeId || field(header, 2) != state.group) {
        protocolError(state); return;
    }
    if (phase == "ABORT") {
        val command = state.active;
        state.snapshot = ""; state.staged = ""; state.active = "";
        if (command == "OPEN_GROUP") { showRequestError(state, command, field(header, 3), "NA"); return; }
        if (command == "GET_MEMBERS") { showRequestError(state, command, field(header, 3), "NA"); return; }
        show(state, "Stream aborted. Press Synchronize."); return;
    }
    if (phase == "BEGIN") {
        var expected = 21; if (state.active == "GET_MEMBERS") { expected = 4; }
        if (count(header, "\t") != expected || count(body, "\n") != 1) { protocolError(state); return; }
        state.staged = ""; state.snapshot = header; return;
    }
    if (state.snapshot == "") { protocolError(state); return; }
    if (phase == "PAGE") {
        var amountIndex = 5; if (state.active == "GET_MEMBERS") { amountIndex = 3; }
        val amount = number(field(header, amountIndex));
        if (amount < 0 || amount > 32 || count(body, "\n") != amount + 1) {
            protocolError(state); return;
        }
        if (state.active != "GET_MEMBERS" &&
            (field(header, 3) != field(state.snapshot, 4) || field(header, 4) != field(state.snapshot, 5))) {
            protocolError(state); return;
        }
        var i = 1;
        while (i <= amount) {
            val record = row(body, i);
            if (count(record, "\t") != 5 || (state.active != "GET_MEMBERS" && !validPoint(record))) { protocolError(state); return; }
            state.staged = append(state.staged, record); i = i + 1;
        }
        return;
    }
    if (phase != "END" || count(header, "\t") != 4 || count(body, "\n") != 1) { protocolError(state); return; }
    val opened = state.active == "OPEN_GROUP";
    val listed = state.active == "GET_MEMBERS";
    if (listed) {
        val version = compareUnsigned(field(header, 3), state.stateVersion);
        if (field(header, 3) != field(state.snapshot, 3) || !version.ok) { protocolError(state); return; }
        if (version.value > 0) { state.stateVersion = field(header, 3); }
        state.members = state.staged;
    } else {
        if (field(header, 3) != field(state.snapshot, 5)) { protocolError(state); return; }
        state.points = state.staged; state.version = field(state.snapshot, 5);
        state.stateVersion = field(state.snapshot, 4); state.closed = field(state.snapshot, 6) == "1";
        state.title = field(state.snapshot, 7); state.map = slice(state.snapshot, "\t", 8, 21);
        state.view.mapStale = false; state.view.savedSnapshot = false;
        state.ready = true;
    }
    state.snapshot = ""; state.staged = ""; state.active = "";
    if (!listed) {
        state.needMembers = true;
        saveMapSnapshot(state);
        if (state.group != field(header, 2)) { return; }
        render(state);
        if (state.group != field(header, 2)) { return; }
        if (opened) { showGroupOpened(state); }
    }
    if (listed) {
        refreshMembersView(state);
        if (state.pending != "") { return; }
    }
    pump(state);
}
fun event(state: AppState, command: String, body: String) {
    if (field(body, 0) != state.group) { return; }
    if (command == "GROUP_ACCESS_ENDED") {
        loseGroupAccess(state, "Group access ended. Create a group or enter an invitation."); return;
    }
    if (command == "RESYNC_REQUIRED" || command == "MAP_RESET") {
        synchronizeGroup(state); return;
    }
    if (command == "GROUP_CLOSED") {
        if (!state.closed) {
            state.closed = true; state.view.savedSnapshot = false;
            cancelPointPreview(state); show(state, "Group closed.");
        }
        return;
    }
    if (command == "GROUP_CHANGED" || command == "MEMBERS_CHANGED") {
        val newer = compareUnsigned(field(body, 1), state.stateVersion);
        if (!newer.ok) { protocolError(state); return; }
        if (newer.value > 0) {
            state.stateVersion = field(body, 1);
            if (command == "GROUP_CHANGED") {
                state.title = field(body, 2); state.view.savedSnapshot = false; render(state);
            }
            if (command == "MEMBERS_CHANGED") {
                state.needMembers = true;
                if (state.pending == "") { pump(state); }
            }
        }
        return;
    }
    if (command != "POINT_ADDED" || !state.ready || state.snapshot != "") { return; }
    if (count(body, "\t") != 9) { protocolError(state); return; }
    val order = compareUnsigned(field(body, 2), state.version);
    if (!order.ok) { protocolError(state); return; }
    if (order.value <= 0) { return; }
    if (field(body, 1) != state.version) { synchronizeGroup(state); return; }
    val point = slice(body, "\t", 4, 9);
    if (!validPoint(point)) { protocolError(state); return; }
    if (find(state.points, field(point, 0)) == "") { state.points = append(state.points, point); }
    state.version = field(body, 2);
    state.view.savedSnapshot = false;
    val stateOrder = compareUnsigned(field(body, 3), state.stateVersion);
    if (stateOrder.ok && stateOrder.value > 0) { state.stateVersion = field(body, 3); }
    render(state);
}
fun onMessageReceived(state: AppState, connection: ConnectionRef, text: String) {
    val key = connectionKey(connection);
    if (!key.ok || key.value != state.connection) { return; }
    val header = row(text, 0); val body = slice(text, "\n", 1, count(text, "\n"));
    if (field(header, 0) != "GM1") { protocolError(state); return; }
    if (field(header, 1) == "EVT" && field(header, 2) == "0") {
        event(state, field(header, 3), body); return;
    }
    if (count(header, "\t") != 5 || field(header, 1) != "RES" ||
        field(header, 2) != state.activeId || field(header, 3) != state.active || state.active == "") {
        protocolError(state); return;
    }
    val command = state.active;
    if (field(header, 4) == "ERR") {
        state.active = ""; state.snapshot = ""; state.staged = "";
        val code = field(body, 0);
        if (command != "GET_MEMBERS") {
            state.rejected = field(body, 1) == "NOT_SAVED";
            state.failedCommand = command;
        }
        if ((command == "OPEN_GROUP" || command == "SYNC" || command == "GET_MEMBERS") &&
            (code == "membership_inactive" || code == "group_not_found" ||
            (command == "OPEN_GROUP" && code == "forbidden"))) {
            loseGroupAccess(state, "Group access ended. Create a group or enter an invitation."); return;
        }
        if (command == "HELLO" && code == "unauthenticated" && state.group != "") {
            loseGroupAccess(state, "Sign-in failed. Check this client's credentials."); return;
        }
        // Keep exact command even for a definite rejection; explicit discard is required.
        showRequestError(state, command, code, field(body, 1));
        return;
    }
    if (field(header, 4) != "OK") { protocolError(state); return; }
    if (command == "OPEN_GROUP" || command == "SYNC" || command == "GET_MEMBERS") {
        stream(state, body); return;
    }
    state.active = "";
    if (command == "HELLO") {
        if (count(body, "\t") != 4 || field(body, 2) != "GM1") { protocolError(state); return; }
        state.participantId = field(body, 0);
        state.authenticated = true; showSignedIn(state, field(body, 3)); pump(state); return;
    }
    if (state.pending != "" && row(state.pending, 0) == command) {
        var expected = 0;
        if (command == "CREATE_GROUP" || command == "UPDATE_GROUP") { expected = 6; }
        if (command == "UPDATE_GROUP") { expected = 5; }
        if (command == "CREATE_INVITE" || command == "ADD_DETECTION" || command == "LEAVE_GROUP") { expected = 7; }
        if (command == "JOIN_GROUP") { expected = 9; }
        if (command == "REVOKE_INVITE" || command == "CLOSE_GROUP") { expected = 6; }
        if (count(body, "\t") != expected) { protocolError(state); return; }
        val savedBody = row(state.pending, 1); var opIndex = 1;
        if (command == "CREATE_GROUP") { opIndex = 0; }
        if (field(body, 1) != field(savedBody, opIndex)) { protocolError(state); return; }
        if (command == "CREATE_GROUP" || command == "JOIN_GROUP") {
            changeSelectedGroup(state, field(body, 0)); resetMapPage(state);
        }
        if (command == "LEAVE_GROUP") {
            changeSelectedGroup(state, "");
        }
        val closed = command == "CLOSE_GROUP" && field(body, 0) == state.group;
        if (closed) {
            state.closed = true; state.view.savedSnapshot = false;
        }
        if (command == "ADD_DETECTION" && field(body, 0) == state.group) {
            state.view.pointOutcome = "Point: saved";
        }
        state.editing = true;
        state.pending = ""; if (!persist(state)) { state.editing = false; return; }
        if (command == "LEAVE_GROUP") {
            forgetMapSnapshot(state);
            state.editing = false;
            showGroupEntry(state, "Left the group. Create a group or enter an invitation.");
            return;
        }
        state.editing = false;
        if (closed) { cancelPointPreview(state); }
        if (command == "CREATE_INVITE") { showInvitation(state, field(body, 2), field(body, 6)); }
        else {
            var message = "Saved: " + command;
            if (closed) { message = "Group closed."; }
            if (command == "UPDATE_GROUP") { message = "Group renamed."; }
            if (command == "REVOKE_INVITE") { message = "Revoked invitation #" + field(body, 2) + "."; }
            if (command == "ADD_DETECTION") { message = "Point ID: " + field(body, 3); }
            show(state, message);
        }
        pump(state);
    }
}
fun onConnectionClosed(state: AppState, connection: ConnectionRef, reason: Int) {
    val key = connectionKey(connection);
    if (key.ok && key.value == state.connection) {
        disconnect(state); show(state, "Connection closed. Reconnect to recover.");
    }
}
