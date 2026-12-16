// GM2 backend. All application decisions live here, executed by GVM.
// Transport, clock, hashing and durable transactions use platform primitives.
class AppState {
    var nextTicket: Int = 0;
    var currentTicket: Int = 0;
    var connections: String = "";
    var seen: String = "";
    var queue: String = "";
    var running: Bool = false;
    var recovering: Bool = false;
    val identities: String;
    val maps: String;
    val config: String;
    constructor(config: String, identities: String, maps: String) {
        this.config = config; this.identities = identities; this.maps = maps;
    }
}
class Mutation {
    var ok: Bool = false;
    var value: String = "";
    var versions: String = "";
    var code: String = "storage_error";
    var outcome: String = "NOT_SAVED";
    var replayed: String = "0";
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
fun change(state: AppState, key: String, index: Int, value: String) {
    val entry = find(state.connections, key);
    if (entry != "") { state.connections = replace(state.connections, key, setField(entry, index, value)); }
}
fun setting(state: AppState, key: String): String { return field(find(state.config, key), 1); }
fun number(text: String): Int {
    val parsed = parseInt(text);
    if (parsed.ok) { return parsed.value; }
    return -1;
}
fun unsigned(text: String, zero: Bool): Bool {
    val checked = compareUnsigned(text, "0");
    return checked.ok && (zero || checked.value > 0);
}
fun integer(text: String, low: Int, high: Int): Bool {
    val parsed = parseInt(text);
    return parsed.ok && formatInt(parsed.value) == text && parsed.value >= low && parsed.value <= high;
}
fun name(text: String, max: Int): Bool { return text != "" && validateField(text, max).ok; }
fun closeKey(key: String) {
    val connection = connectionByKey(number(key));
    if (connection.ok) { closeConnection(connection.value); }
}
fun send(key: String, text: String): Bool {
    val connection = connectionByKey(number(key));
    if (!connection.ok) { return false; }
    val sent = sendText(connection.value, text);
    if (!sent.ok) { closeConnection(connection.value); }
    return sent.ok;
}
fun response(state: AppState, key: String, rid: String, command: String, body: String): Bool {
    val streaming = command == "OPEN_GROUP" || command == "SYNC" || command == "GET_MEMBERS";
    val phase = field(row(body, 0), 0);
    // The peer may send its next request as soon as the terminal reply reaches it.
    // Clear admission before the yielding send; the global dispatcher still serializes execution.
    if (!streaming || phase == "END" || phase == "ABORT") { change(state, key, 6, "0"); }
    return send(key, "GM2\tRES\t" + rid + "\t" + command + "\tOK\n" + body);
}
fun failure(state: AppState, key: String, rid: String, command: String, code: String, outcome: String) {
    change(state, key, 6, "0");
    send(key, "GM2\tRES\t" + rid + "\t" + command + "\tERR\n" + code + "\t" + outcome + "\tRequest rejected");
}
fun broadcast(state: AppState, group: String, event: String, body: String) {
    val entries = state.connections; var i = 0; val n = count(entries, "\n");
    while (i < n) {
        val entry = row(entries, i);
        if (field(entry, 4) == group && field(entry, 5) == "1") {
            send(field(entry, 0), "GM2\tEVT\t0\t" + event + "\n" + body);
        }
        i = i + 1;
    }
}
fun authorised(group: String, participant: String): String {
    val member = dbGetGroupMembership(group, participant);
    if (!member.ok) {
        if (member.errorCode == 5) { return "membership_inactive"; }
        return "storage_error";
    }
    if (field(member.value, 4) != "") { return "membership_inactive"; }
    return "";
}
fun callMutation(command: String, record: String): TextResult {
    if (command == "CREATE_GROUP") { return dbCreateGroup(record); }
    if (command == "CREATE_INVITE") { return dbCreateInvitation(record); }
    if (command == "JOIN_GROUP") { return dbJoinGroupByInvitation(record); }
    if (command == "ADD_DETECTION") { return dbSaveGroupDetectionGeo(record); }
    if (command == "UPDATE_GROUP") { return dbUpdateGroup(record); }
    if (command == "REVOKE_INVITE") { return dbRevokeInvitation(record); }
    if (command == "LEAVE_GROUP") { return dbLeaveGroup(record); }
    return dbCloseGroup(record);
}
fun mutate(state: AppState, command: String, record: String, author: String, scope: String, op: String, replay: Bool): Mutation {
    val result = Mutation();
    if (replay) { result.replayed = "1"; }
    var saved = callMutation(command, record);
    if (!saved.ok) {
        if (saved.errorCode == 6) {
            result.code = "operation_conflict";
            if (!replay && command == "UPDATE_GROUP") { result.code = "version_conflict"; }
            return result;
        }
        if (saved.errorCode == 1) {
            result.code = "invalid_message";
            if (command == "CLOSE_GROUP") { result.code = "invalid_time"; }
            return result;
        }
        if (saved.errorCode == 7) { result.code = "forbidden"; return result; }
        val recovered = dbGetOperationResult(author, scope, op);
        if (recovered.ok) {
            saved = callMutation(command, record);
            if (!saved.ok && saved.errorCode == 6) { result.code = "operation_conflict"; return result; }
            if (saved.ok) { broadcast(state, scope, "RESYNC_REQUIRED", scope); }
        } else {
            if (recovered.errorCode != 5) {
                result.outcome = "UNKNOWN"; state.recovering = true;
            } else { state.recovering = false; }
            return result;
        }
    }
    if (!saved.ok) { result.outcome = "UNKNOWN"; state.recovering = true; return result; }
    result.ok = true; result.value = saved.value;
    val operation = dbGetOperationResult(author, scope, op);
    if (operation.ok) { result.versions = field(operation.value, 2) + "\t" + field(operation.value, 3); }
    else { state.recovering = true; }
    return result;
}

fun validMap(state: AppState, map: String): Bool {
    var i = 0; val n = count(state.maps, "\n");
    while (i < n) { if (row(state.maps, i) == map) { return true; } i = i + 1; }
    return false;
}
fun validIdentities(table: String): Bool {
    var i = 0; var entries = 0; val total = count(table, "\n");
    while (i < total) {
        val entry = row(table, i);
        if (entry != "") {
            if (count(entry, "\t") != 2 || !name(field(entry, 0), 256) || utf8Size(field(entry, 1)).value != 64 || !validateHex(field(entry, 1), 32).ok) { return false; }
            var previous = 0;
            while (previous < i) {
                if (field(row(table, previous), 0) == field(entry, 0)) { return false; }
                previous = previous + 1;
            }
            entries = entries + 1;
        } else {
            if (i != total - 1) { return false; }
        }
        i = i + 1;
    }
    return entries > 0;
}
fun validMaps(table: String): Bool {
    var i = 0; var entries = 0; val total = count(table, "\n");
    while (i < total) {
        val entry = row(table, i);
        if (entry != "") {
            if (count(entry, "\t") != 13 || !unsigned(field(entry, 0), false) || !unsigned(field(entry, 1), false) || !unsigned(field(entry, 2), false)) { return false; }
            var coordinate = 3;
            while (coordinate <= 10) {
                if (!integer(field(entry, coordinate), -2147483647 - 1, 2147483647)) { return false; }
                coordinate = coordinate + 1;
            }
            if (!unsigned(field(entry, 11), false) || compareUnsigned(field(entry, 11), "4294967295").value > 0 || !integer(field(entry, 12), 0, 35999)) { return false; }
            if (number(field(entry, 7)) >= number(field(entry, 9)) || number(field(entry, 8)) >= number(field(entry, 10)) || number(field(entry, 5)) < number(field(entry, 7)) || number(field(entry, 5)) > number(field(entry, 9)) || number(field(entry, 6)) < number(field(entry, 8)) || number(field(entry, 6)) > number(field(entry, 10))) { return false; }
            entries = entries + 1;
        } else {
            if (i != total - 1) { return false; }
        }
        i = i + 1;
    }
    return entries > 0;
}
fun snapshot(state: AppState, key: String, rid: String, command: String, group: String, participant: String) {
    val permission = authorised(group, participant);
    if (permission != "") { failure(state, key, rid, command, permission, "NA"); return; }
    val info = dbGetGroup(group);
    if (!info.ok) { failure(state, key, rid, command, "storage_error", "NA"); return; }
    if (command == "SYNC" && field(find(state.connections, key), 4) != group) {
        failure(state, key, rid, command, "forbidden", "NA"); return;
    }
    change(state, key, 4, group); change(state, key, 5, "0");
    var cursor = ""; var first = true; var version = ""; var complete = false;
    while (!complete) {
        val page = dbReadMapSnapshotGeo(group, cursor);
        if (!page.ok) { response(state, key, rid, command, "ABORT\t" + rid + "\t" + group + "\tstorage_error"); return; }
        val header = row(page.value, 0); val status = field(header, 1);
        if (status == "4") { response(state, key, rid, command, "ABORT\t" + rid + "\t" + group + "\tversion_conflict"); return; }
        version = field(header, 4);
        if (first) {
            var closed = "0"; if (field(info.value, 6) != "") { closed = "1"; }
            if (!response(state, key, rid, command, "BEGIN\t" + rid + "\t" + group + "\t" + field(info.value, 2) + "\t" + field(header, 3) + "\t" + version + "\t" + closed + "\t" + field(info.value, 7) + "\t" + slice(header, "\t", 5, 18))) { return; }
            first = false;
        }
        val total = count(page.value, "\n");
        var records = slice(page.value, "\n", 1, total);
        var amount = total - 1;
        if (records == "") { amount = 0; }
        var body = "PAGE\t" + rid + "\t" + group + "\t" + field(header, 3) + "\t" + version + "\t" + formatInt(amount);
        if (amount > 0) { body = body + "\n" + records; }
        if (!response(state, key, rid, command, body)) { return; }
        cursor = field(header, 0); complete = status == "2" || status == "3";
    }
    if (response(state, key, rid, command, "END\t" + rid + "\t" + group + "\t" + version)) { change(state, key, 5, "1"); }
}
fun members(state: AppState, key: String, rid: String, group: String, participant: String) {
    val permission = authorised(group, participant);
    if (permission != "") { failure(state, key, rid, "GET_MEMBERS", permission, "NA"); return; }
    val info = dbGetGroup(group);
    if (!info.ok) { failure(state, key, rid, "GET_MEMBERS", "storage_error", "NA"); return; }
    val version = field(info.value, 3);
    if (!response(state, key, rid, "GET_MEMBERS", "BEGIN\t" + rid + "\t" + group + "\t" + version)) { return; }
    var cursor = ""; var complete = false;
    while (!complete) {
        val page = dbListGroupMembers(group, cursor);
        if (!page.ok) { response(state, key, rid, "GET_MEMBERS", "ABORT\t" + rid + "\t" + group + "\tstorage_error"); return; }
        var i = 1; val n = count(page.value, "\n"); var entries = ""; var amount = 0;
        while (i < n) {
            val member = row(page.value, i);
            if (member != "") {
                val person = dbGetParticipant(field(member, 1));
                if (!person.ok) { response(state, key, rid, "GET_MEMBERS", "ABORT\t" + rid + "\t" + group + "\tstorage_error"); return; }
                entries = append(entries, field(member, 1) + "\t" + field(person.value, 2) + "\t" + slice(member, "\t", 2, 5));
                amount = amount + 1;
            }
            i = i + 1;
        }
        var body = "PAGE\t" + rid + "\t" + group + "\t" + formatInt(amount);
        if (amount > 0) { body = body + "\n" + entries; }
        if (!response(state, key, rid, "GET_MEMBERS", body)) { return; }
        cursor = row(page.value, 0); complete = cursor == "";
    }
    response(state, key, rid, "GET_MEMBERS", "END\t" + rid + "\t" + group + "\t" + version);
}
fun pointCount(group: String): Int {
    var cursor = ""; var total = 0; var complete = false;
    while (!complete) {
        val page = dbReadMapSnapshotGeo(group, cursor);
        if (!page.ok) { return -1; }
        var i = 1; val n = count(page.value, "\n");
        while (i < n) { if (row(page.value, i) != "") { total = total + 1; } i = i + 1; }
        val header = row(page.value, 0);
        if (field(header, 1) == "4") { return -1; }
        cursor = field(header, 0); complete = cursor == "";
    }
    return total;
}
fun mutationCommand(command: String): Bool {
    return command == "REPLAY_LEGACY_DETECTION" || command == "CREATE_GROUP" || command == "CREATE_INVITE" || command == "JOIN_GROUP" || command == "ADD_DETECTION" || command == "UPDATE_GROUP" || command == "REVOKE_INVITE" || command == "LEAVE_GROUP" || command == "CLOSE_GROUP";
}
fun handle(state: AppState, key: String, head: String, body: String) {
    val rid = field(head, 2); val command = field(head, 3); val n = count(body, "\t");
    val connection = find(state.connections, key);
    if (connection == "") { return; }
    val participant = field(connection, 1);
    var outcome = "NA";
    if (mutationCommand(command)) { outcome = "NOT_SAVED"; }
    if (command == "HELLO") {
        if (participant != "" || n != 3 || !name(field(body, 0), 256) || !name(field(body, 2), 128)) {
            failure(state, key, rid, command, "invalid_message", "NA"); return;
        }
        val identity = find(state.identities, field(body, 0));
        if (identity == "" || field(identity, 1) != field(body, 1)) { failure(state, key, rid, command, "unauthenticated", "NA"); return; }
        val person = dbRegisterParticipant(field(body, 0), field(body, 2));
        val time = unixTimeMs();
        if (!person.ok || !time.ok) { failure(state, key, rid, command, "storage_error", "NA"); return; }
        change(state, key, 1, field(person.value, 0)); change(state, key, 2, field(person.value, 1)); change(state, key, 3, field(person.value, 2));
        response(state, key, rid, command, field(person.value, 0) + "\t" + field(person.value, 2) + "\tGM2\t" + time.value); return;
    }
    if (participant == "") { failure(state, key, rid, command, "unauthenticated", outcome); return; }
    if (command == "PING") {
        if (body != "") { failure(state, key, rid, command, "invalid_message", "NA"); return; }
        val time = unixTimeMs();
        if (time.ok) { response(state, key, rid, command, "PONG\t" + time.value); }
        else { failure(state, key, rid, command, "storage_error", "NA"); }
        return;
    }
    if (command == "OPEN_GROUP" || command == "SYNC" || command == "GET_MEMBERS") {
        if (n != 1 || !unsigned(body, false)) { failure(state, key, rid, command, "invalid_message", "NA"); return; }
        if (command == "GET_MEMBERS") { members(state, key, rid, body, participant); }
        else { snapshot(state, key, rid, command, body, participant); }
        return;
    }
    if (!mutationCommand(command)) { failure(state, key, rid, command, "invalid_message", "NA"); return; }
    var group = field(body, 0); var op = field(body, 1); var stamp = field(body, 2);
    if (command == "CREATE_GROUP") { group = "0"; op = field(body, 0); stamp = field(body, 1); }
    var valid = unsigned(group, command == "CREATE_GROUP") && unsigned(op, false);
    if (command == "CREATE_GROUP") { valid = valid && n == 16 && unsigned(stamp, true) && name(field(body, 2), 128); }
    if (command == "CREATE_INVITE" || command == "LEAVE_GROUP" || command == "CLOSE_GROUP") { valid = valid && n == 3 && unsigned(stamp, true); }
    if (command == "JOIN_GROUP") { valid = valid && n == 4 && unsigned(stamp, true) && utf8Size(field(body, 3)).value == 64 && validateHex(field(body, 3), 32).ok; }
    if (command == "REVOKE_INVITE") { valid = valid && n == 4 && unsigned(stamp, true) && unsigned(field(body, 3), false); }
    if (command == "UPDATE_GROUP") { valid = valid && (n == 4 || n == 17) && unsigned(stamp, false) && validateField(field(body, 3), 128).ok; }
    val legacy = command == "REPLAY_LEGACY_DETECTION";
    if (command == "ADD_DETECTION" || legacy) {
        valid = valid && n == 11 && unsigned(stamp, false) && unsigned(field(body, 3), true) && validateField(field(body, 4), 128).ok;
        var latLimit = 90000000; var lonLimit = 180000000;
        if (legacy) { latLimit = 1000000; lonLimit = 1000000; }
        if (!valid || !integer(field(body, 5), -latLimit, latLimit) || !integer(field(body, 6), -lonLimit, lonLimit)) {
            failure(state, key, rid, command, "invalid_message", outcome); return;
        }
        if (!integer(field(body, 7), 0, 35999) || !integer(field(body, 8), 0, 1000000) || (field(body, 9) != "" && !integer(field(body, 9), 0, 10000)) || !validateHex(field(body, 10), 256).ok) {
            failure(state, key, rid, command, "invalid_measurement", outcome); return;
        }
    }
    if (!valid) { failure(state, key, rid, command, "invalid_message", outcome); return; }
    val old = dbGetOperationResult(participant, group, op);
    val replay = old.ok;
    if (!replay && old.errorCode != 5) { state.recovering = true; failure(state, key, rid, command, "storage_error", "UNKNOWN"); return; }
    state.recovering = false;
    var info = ""; var previousMap = ""; var previousState = "";
    if (group != "0") {
        val read = dbGetGroup(group);
        if (!read.ok) {
            if (legacy && read.errorCode != 5) { failure(state, key, rid, command, "storage_error", "UNKNOWN"); return; }
            var code = "storage_error"; if (read.errorCode == 5) { code = "group_not_found"; }
            failure(state, key, rid, command, code, outcome); return;
        }
        info = read.value; previousState = field(info, 3); previousMap = field(info, 4);
    }
    if (legacy) {
        val original = op + "\t" + group + "\t" + participant + "\t" + stamp + "\t" + field(info, 2) + "\t" + slice(body, "\t", 3, 11);
        val prior = dbReplayLegacyGroupDetection(original);
        if (prior.ok) {
            response(state, key, rid, command, group + "\t" + op + "\t" + prior.value + "\t1");
        } else {
            if (prior.errorCode == 5) { failure(state, key, rid, command, "legacy_detection_not_saved", "NOT_SAVED"); }
            else {
                if (prior.errorCode == 6) { failure(state, key, rid, command, "operation_conflict", "NOT_SAVED"); }
                else { state.recovering = true; failure(state, key, rid, command, "storage_error", "UNKNOWN"); }
            }
        }
        return;
    }
    if (!replay) {
        if (command != "CREATE_GROUP" && command != "JOIN_GROUP") {
            val permission = authorised(group, participant);
            if (permission != "") { failure(state, key, rid, command, permission, outcome); return; }
            if ((command == "CREATE_INVITE" || command == "REVOKE_INVITE" || command == "UPDATE_GROUP" || command == "CLOSE_GROUP") && field(info, 1) != participant) { failure(state, key, rid, command, "forbidden", outcome); return; }
        }
        if (group != "0" && field(info, 6) != "") { failure(state, key, rid, command, "group_closed", outcome); return; }
        if (command == "ADD_DETECTION" && field(connection, 4) != group) { failure(state, key, rid, command, "forbidden", outcome); return; }
        if (command == "UPDATE_GROUP" && stamp != previousState) { failure(state, key, rid, command, "version_conflict", outcome); return; }
        if (command == "LEAVE_GROUP" && field(info, 1) == participant) { failure(state, key, rid, command, "forbidden", outcome); return; }
        if (command == "ADD_DETECTION") {
            if (!checkTimestamp(field(body, 3), -1, 30000).ok || compareUnsigned(field(body, 3), field(info, 5)).value < 0) { failure(state, key, rid, command, "invalid_time", outcome); return; }
            if (stamp != field(info, 10)) { failure(state, key, rid, command, "invalid_measurement", outcome); return; }
            val points = pointCount(group);
            if (points < 0) { failure(state, key, rid, command, "storage_error", outcome); return; }
            if (points >= number(setting(state, "max_points"))) { failure(state, key, rid, command, "server_busy", outcome); return; }
        } else {
            if (command != "UPDATE_GROUP" && !checkTimestamp(stamp, 300000, 300000).ok) { failure(state, key, rid, command, "invalid_time", outcome); return; }
        }
        if (command == "CREATE_GROUP" && !validMap(state, slice(body, "\t", 3, 16))) { failure(state, key, rid, command, "invalid_message", outcome); return; }
        if (command == "UPDATE_GROUP" && n == 17 && !validMap(state, slice(body, "\t", 4, 17))) { failure(state, key, rid, command, "invalid_message", outcome); return; }
    }
    var record = ""; var codeValue = "";
    if (command == "CREATE_GROUP") { record = op + "\t" + field(connection, 2) + "\t" + field(connection, 3) + "\t" + field(body, 2) + "\t" + stamp + "\t" + slice(body, "\t", 3, 16); }
    if (command == "CREATE_INVITE") {
        val generated = hmacSha256(setting(state, "server_master_key"), "GM1-INVITE\t" + setting(state, "server_id") + "\t" + group + "\t" + participant + "\t" + op);
        if (!generated.ok) { failure(state, key, rid, command, "storage_error", outcome); return; }
        codeValue = generated.value; val verifier = sha256(codeValue);
        if (!verifier.ok) { failure(state, key, rid, command, "storage_error", outcome); return; }
        record = op + "\t" + group + "\t" + participant + "\t" + verifier.value + "\t" + stamp;
    }
    if (command == "JOIN_GROUP") {
        val verifier = sha256(field(body, 3));
        if (!verifier.ok) { failure(state, key, rid, command, "storage_error", outcome); return; }
        if (!replay) {
            val invite = dbFindInvitation(verifier.value);
            if (!invite.ok || field(invite.value, 1) != group || field(invite.value, 3) != "") { failure(state, key, rid, command, "invalid_invite", outcome); return; }
        }
        record = op + "\t" + group + "\t" + participant + "\t" + verifier.value + "\t" + stamp;
    }
    if (command == "ADD_DETECTION") { record = op + "\t" + group + "\t" + participant + "\t" + stamp + "\t" + field(info, 2) + "\t" + slice(body, "\t", 3, 11); }
    if (command == "UPDATE_GROUP") { record = op + "\t" + group + "\t" + participant + "\t" + slice(body, "\t", 2, n); }
    if (command == "REVOKE_INVITE") { record = op + "\t" + group + "\t" + participant + "\t" + field(body, 3) + "\t" + stamp; }
    if (command == "LEAVE_GROUP" || command == "CLOSE_GROUP") { record = op + "\t" + group + "\t" + participant + "\t" + stamp; }
    val result = mutate(state, command, record, participant, group, op, replay);
    if (!result.ok) { failure(state, key, rid, command, result.code, result.outcome); return; }
    if (result.versions == "") { closeKey(key); broadcast(state, group, "RESYNC_REQUIRED", group); return; }
    val stateVersion = field(result.versions, 0); val mapVersion = field(result.versions, 1);
    var ack = group + "\t" + op;
    if (command == "CREATE_GROUP") { group = field(result.value, 0); ack = group + "\t" + op + "\t" + field(result.value, 2); }
    if (command == "CREATE_INVITE" || command == "REVOKE_INVITE") { ack = ack + "\t" + field(result.value, 0); }
    if (command == "JOIN_GROUP") { ack = ack + "\t" + slice(result.value, "\t", 1, 4); }
    if (command == "ADD_DETECTION") { ack = ack + "\t" + field(result.value, 0) + "\t" + field(result.value, 1); }
    if (command == "LEAVE_GROUP") { ack = ack + "\t" + participant + "\t" + field(result.value, 4); }
    if (command == "CLOSE_GROUP") { ack = ack + "\t" + field(result.value, 6); }
    ack = ack + "\t" + result.versions + "\t" + result.replayed;
    if (command == "CREATE_INVITE") { ack = ack + "\tgonmap1:" + setting(state, "public_ipv4") + ":" + setting(state, "public_port") + ":" + group + ":" + codeValue; }
    response(state, key, rid, command, ack);
    if (replay) { return; }
    if (command == "ADD_DETECTION") { broadcast(state, group, "POINT_ADDED", group + "\t" + previousMap + "\t" + mapVersion + "\t" + stateVersion + "\t" + field(result.value, 1) + "\t" + field(result.value, 0) + "\t1\t" + field(body, 5) + "\t" + field(body, 6)); }
    if (command == "UPDATE_GROUP" && stateVersion != previousState) {
        if (mapVersion != previousMap) { broadcast(state, group, "MAP_RESET", group + "\t" + mapVersion + "\t" + stateVersion); }
        if (field(result.value, 7) != field(info, 7)) { broadcast(state, group, "GROUP_CHANGED", group + "\t" + stateVersion + "\t" + field(result.value, 7)); }
    }
    if (command == "JOIN_GROUP" && stateVersion != previousState) { broadcast(state, group, "MEMBERS_CHANGED", group + "\t" + stateVersion); }
    if (command == "LEAVE_GROUP" && stateVersion != previousState) {
        val entries = state.connections; var i = 0; val total = count(entries, "\n");
        while (i < total) {
            val entry = row(entries, i);
            if (field(entry, 1) == participant && field(entry, 4) == group) {
                val target = field(entry, 0); change(state, target, 4, ""); change(state, target, 5, "0");
                send(target, "GM2\tEVT\t0\tGROUP_ACCESS_ENDED\n" + group + "\t" + stateVersion + "\tleft");
            }
            i = i + 1;
        }
        broadcast(state, group, "MEMBERS_CHANGED", group + "\t" + stateVersion);
    }
    if (command == "CLOSE_GROUP" && stateVersion != previousState) { broadcast(state, group, "GROUP_CLOSED", group + "\t" + stateVersion); }
}

fun main() {
    val config = readText("server.conf"); val identities = readText("identities.conf"); val maps = readText("maps.conf");
    if (!config.ok || !identities.ok || !maps.ok) { println("GM2 startup failed: configuration unavailable"); return; }
    val state = AppState(config.value, identities.value, maps.value);
    if (!integer(setting(state, "listen_port"), 1, 65535) || !integer(setting(state, "public_port"), 1, 65535) || !name(setting(state, "public_ipv4"), 64) || !name(setting(state, "server_id"), 64) || utf8Size(setting(state, "server_master_key")).value != 64 || !validateHex(setting(state, "server_master_key"), 32).ok || !integer(setting(state, "max_connections"), 1, 128) || !integer(setting(state, "max_queue"), 1, 128) || !integer(setting(state, "max_points"), 1, 100000)) { println("GM2 startup failed: invalid configuration"); return; }
    if (!validIdentities(state.identities)) { println("GM2 startup failed: invalid identities"); return; }
    if (!validMaps(state.maps)) { println("GM2 startup failed: invalid maps"); return; }
    bindAppState(state);
    val database = dbListGroups("");
    if (!database.ok) { println("GM2 startup failed: database unavailable"); return; }
    val listener = listen(number(setting(state, "listen_port")));
    if (!listener.ok) { println("GM2 startup failed: listener unavailable"); return; }
    println("GM2 READY");
}
fun acceptConnection(state: AppState, listener: ListenerRef, connection: ConnectionRef) {
    val id = connectionKey(connection);
    if (!id.ok || count(state.connections, "\n") >= number(setting(state, "max_connections"))) { closeConnection(connection); return; }
    state.connections = append(state.connections, formatInt(id.value) + "\t\t\t\t\t0\t0\t0");
}
fun forgetConnection(state: AppState, connection: ConnectionRef, reason: Int) {
    val id = connectionKey(connection);
    if (!id.ok) { return; }
    val key = formatInt(id.value);
    state.connections = replace(state.connections, key, "");
    state.seen = replace(state.seen, key, "");
}
fun handleMessage(state: AppState, connection: ConnectionRef, text: String, overloaded: Bool) {
    val id = connectionKey(connection);
    if (!id.ok) { closeConnection(connection); return; }
    val key = formatInt(id.value); val entry = find(state.connections, key);
    if (entry == "") { closeConnection(connection); return; }
    val head = row(text, 0); val body = row(text, 1); val rid = field(head, 2);
    if (utf8Size(text).value > 4096 || count(text, "\n") != 2 || count(head, "\t") != 4 || field(head, 0) != "GM2" || field(head, 1) != "REQ" || !unsigned(rid, false) || !name(field(head, 3), 64) || field(entry, 6) == "1" || number(field(entry, 7)) >= 4096) { closeConnection(connection); return; }
    val requests = state.seen; var i = 0; val total = count(requests, "\n");
    while (i < total) { if (row(requests, i) == key + "\t" + rid) { closeConnection(connection); return; } i = i + 1; }
    state.seen = append(state.seen, key + "\t" + rid);
    change(state, key, 7, formatInt(number(field(entry, 7)) + 1));
    if (overloaded || count(state.queue, "\n") / 3 >= number(setting(state, "max_queue"))) {
        var outcome = "NA"; if (mutationCommand(field(head, 3))) { outcome = "NOT_SAVED"; }
        failure(state, key, rid, field(head, 3), "server_busy", outcome); return;
    }
    change(state, key, 6, "1");
    state.queue = append(state.queue, key + "\n" + text);
    if (state.running) { return; }
    state.running = true;
    while (state.queue != "") {
        val queued = state.queue; val target = row(queued, 0); val commandHead = row(queued, 1); val commandBody = row(queued, 2);
        state.queue = slice(queued, "\n", 3, count(queued, "\n"));
        if (find(state.connections, target) != "" && connectionByKey(number(target)).ok) { handle(state, target, commandHead, commandBody); }
    }
    state.running = false;
}

// CLI GVM starts each new callback with a fresh 1024-instruction slice.
// Ticket reservation is the first 10 instructions: no CALL, native I/O or yield.
// check_atomic_entry.py verifies this bound on the emitted bytecode.
fun waitTurn(state: AppState, ticket: Int) {
    while (state.currentTicket != ticket) {
        // An existing asynchronous read yields to the owner without a CPU spin.
        readText("server.conf");
    }
}
fun onConnectionAccepted(state: AppState, listener: ListenerRef, connection: ConnectionRef) {
    val ticket = state.nextTicket;
    state.nextTicket = (ticket + 1) % 2147483647;
    waitTurn(state, ticket);
    acceptConnection(state, listener, connection);
    state.currentTicket = (ticket + 1) % 2147483647;
}
fun onConnectionClosed(state: AppState, connection: ConnectionRef, reason: Int) {
    val ticket = state.nextTicket;
    state.nextTicket = (ticket + 1) % 2147483647;
    waitTurn(state, ticket);
    forgetConnection(state, connection, reason);
    state.currentTicket = (ticket + 1) % 2147483647;
}
fun onMessageReceived(state: AppState, connection: ConnectionRef, text: String) {
    val ticket = state.nextTicket;
    state.nextTicket = (ticket + 1) % 2147483647;
    val current = state.currentTicket;
    var backlog = ticket - current;
    if (backlog < 0) { backlog = 2147483647 - current + ticket; }
    val overloaded = backlog >= number(setting(state, "max_queue"));
    waitTurn(state, ticket);
    handleMessage(state, connection, text, overloaded);
    state.currentTicket = (ticket + 1) % 2147483647;
}
