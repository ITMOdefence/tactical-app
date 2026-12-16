fun testConfig(address: String, identity: String): String {
    return "address\t" + address + "\nport\t5000\nstable_id\t" + identity;
}

fun reply(state: Session, status: String, body: String) {
    receiveSession(state, "GM2\tRES\t" + state.activeId + "\t" + state.active + "\t" + status + "\n" + body);
}

fun startRequest(state: Session, command: String, id: String, group: String) {
    state.active = command;
    state.activeId = id;
    state.activeGroup = group;
    state.responseMs = 15000;
}

fun snapshotBegin(id: String, version: String): String {
    return "BEGIN\t" + id + "\t42\t9\t7\t" + version + "\t0\tExample\t1\t1\t1\t0\t0\t0\t0\t-1000\t-1000\t1000\t1000\t1000000\t0";
}

fun testSnapshot(): Bool {
    val config = testConfig("127.0.0.1", "test");
    val state = Session(config);
    loadSession(state);
    openGroup(state, "42");

    startRequest(state, "OPEN_GROUP", "1", "42");
    reply(state, "OK", snapshotBegin("1", "3"));
    reply(state, "OK", "PAGE\t1\t42\t7\t3\t1\n90\t10\t1\t1\t2");
    if (state.points != "" || !state.stale || state.active != "OPEN_GROUP") { return false; }
    reply(state, "OK", "END\t1\t42\t3");
    if (!state.subscribed || state.stale || state.version != "3" ||
        state.points != "90\t10\t1\t1\t2") { return false; }

    startRequest(state, "SYNC", "2", "42");
    reply(state, "OK", snapshotBegin("2", "4"));
    reply(state, "OK", "PAGE\t2\t42\t7\t4\t1\n91\t11\t1\t3\t4");
    scheduleReconnect(state, "Dropped during PAGE");
    if (!state.stale || state.version != "3" || state.staged != "" || state.active != "") { return false; }

    val restored = Session(config);
    loadSession(restored);
    if (!restored.stale || restored.group != "42" || restored.version != "3" ||
        restored.points != state.points || restored.role != "") { return false; }
    val otherServer = Session(testConfig("127.0.0.2", "test"));
    loadSession(otherServer);
    if (otherServer.map != "" || otherServer.points != "") { return false; }
    val otherIdentity = Session(testConfig("127.0.0.1", "other"));
    loadSession(otherIdentity);
    if (otherIdentity.map != "" || otherIdentity.points != "") { return false; }

    startRequest(restored, "SYNC", "3", "42");
    reply(restored, "OK", snapshotBegin("3", "4"));
    reply(restored, "OK", "PAGE\t3\t42\t7\t4\t0");
    receiveEvent(restored, "RESYNC_REQUIRED", "42");
    reply(restored, "OK", "END\t3\t42\t4");
    if (restored.version != "3" || !restored.needSync || !restored.stale) { return false; }
    restored.needSync = false;
    startRequest(restored, "SYNC", "4", "42");
    reply(restored, "OK", snapshotBegin("4", "4"));
    reply(restored, "OK", "PAGE\t4\t42\t7\t4\t0");
    reply(restored, "OK", "END\t4\t42\t4");
    if (restored.stale || restored.points != "" || restored.version != "4") { return false; }

    receiveEvent(restored, "POINT_ADDED", "42\t5\t6\t9\t91\t11\t1\t3\t4");
    if (!restored.needSync || !restored.stale || restored.version != "4") { return false; }
    restored.needSync = false;
    receiveEvent(restored, "MAP_RESET", "42\t7\t10");
    if (!restored.needSync || restored.version != "4") { return false; }
    receiveEvent(restored, "GROUP_CLOSED", "42\t11");
    if (!restored.closed || restored.group != "42") { return false; }
    receiveEvent(restored, "GROUP_ACCESS_ENDED", "42\t12\tleft");
    val disk = readText("client.snapshot");
    val afterLeave = Session(config);
    loadSession(afterLeave);
    return disk.ok && disk.value == "" && afterLeave.group == "" && afterLeave.map == "";
}

fun testMembers(): Bool {
    val state = Session(testConfig("127.0.0.1", "test"));
    startRequest(state, "HELLO", "1", "");
    reply(state, "OK", "18446744073709551615\tMe\tGM2\t1000000000000");
    state.group = "42";
    state.subscribed = true;
    startRequest(state, "GET_MEMBERS", "2", "42");
    state.needMembers = false;
    reply(state, "OK", "BEGIN\t2\t42\t7");
    reply(state, "OK", "PAGE\t2\t42\t2\n1\tMe\t1\t12\t13\n18446744073709551615\tMe\t2\t14\t");
    if (state.members != "" || state.role != "") { return false; }
    receiveEvent(state, "MEMBERS_CHANGED", "42\t8");
    if (!state.needMembers || state.active != "GET_MEMBERS") { return false; }
    // With no transport in this test, pump can consume the refresh flag on END.
    state.status = "OFFLINE";
    reply(state, "OK", "END\t2\t42\t7");
    return state.role == "2" && state.membersVersion == "7" && state.needMembers &&
        count(state.members, "\n") == 2;
}

fun testJournal(): Bool {
    val config = testConfig("127.0.0.1", "test");
    val state = Session(config);
    loadSession(state);
    state.status = "ONLINE";
    val command = "ADD_DETECTION";
    val body = "42\t1\t1\t1000000000000\t\t1200\t-300\t9000\t1200\t\t";
    if (!mutate(state, command, "42\t", "\t1\t1000000000000\t\t1200\t-300\t9000\t1200\t\t")) { return false; }

    val recovered = Session(config);
    loadSession(recovered);
    if (recovered.pendingBody != body || recovered.pendingCommand != command || recovered.canDiscard) { return false; }
    startRequest(recovered, command, "5", "");
    reply(recovered, "ERR", "server_busy\tNOT_SAVED\tTry again");
    if (!recovered.canDiscard) { return false; }
    sendPending(recovered);
    if (recovered.canDiscard || recovered.pendingBody != body) { return false; }
    discardOperation(recovered);
    if (recovered.pendingBody != body) { return false; }

    startRequest(recovered, command, "6", "");
    reply(recovered, "ERR", "storage_error\tUNKNOWN\tUnknown");
    if (recovered.canDiscard || recovered.pendingBody != body || !recovered.retryPending) { return false; }
    startRequest(recovered, command, "7", "");
    reply(recovered, "OK", "42\t1\t10\t90\t8\t4\t1");
    val afterAck = Session(config);
    loadSession(afterAck);
    if (recovered.lastOutcome != "ACK" || afterAck.pendingCommand != "" || afterAck.counter != 1) { return false; }

    afterAck.status = "ONLINE";
    if (!mutate(afterAck, "CLOSE_GROUP", "42\t", "\t1000000000000")) { return false; }
    startRequest(afterAck, "CLOSE_GROUP", "8", "");
    reply(afterAck, "ERR", "forbidden\tNOT_SAVED\tDenied");
    discardOperation(afterAck);
    return afterAck.pendingCommand == "" && afterAck.counter == 2 && !afterAck.canDiscard;
}

fun testTimeout(): Bool {
    val state = Session(testConfig("127.0.0.1", "test"));
    state.pendingCommand = "LEAVE_GROUP";
    state.pendingBody = "42\t1\t1000000000000";
    state.lastOutcome = "PENDING";
    startRequest(state, "LEAVE_GROUP", "2", "");
    tickSession(state, 2147483000);
    tickSession(state, 5);
    if (state.responseMs != 14347) { return false; }
    tickSession(state, 14351);
    if (state.active != "LEAVE_GROUP" || state.responseMs != 1) { return false; }
    tickSession(state, 14352);
    if (state.active != "" || state.retryMs != 1000 || state.retryDelay != 2000 ||
        state.lastOutcome != "UNKNOWN" || !state.retryPending || state.pendingBody == "") { return false; }
    tickSession(state, 15351);
    if (state.retryMs != 1 || state.status != "WAIT_RECONNECT") { return false; }
    scheduleReconnect(state, "retry failed");
    if (state.retryMs != 2000 || state.retryDelay != 4000) { return false; }
    var i = 0;
    while (i < 6) { scheduleReconnect(state, "retry failed"); i = i + 1; }
    return state.retryMs == 30000 && state.retryDelay == 30000;
}

fun testLegacyJournal(): Bool {
    val config = testConfig("127.0.0.1", "test");
    val body = "42\t19\t1\t1000000000000\t\t1200\t-300\t9000\t1200\t\t";
    if (!writeText("client.state", "TC1\ntest\n19\n42\nADD_DETECTION\n" + body).ok) { return false; }
    val migrated = Session(config);
    loadSession(migrated);
    val journal = readText("client.state");
    if (migrated.locked || migrated.counter != 19 || !migrated.retryPending ||
        migrated.pendingCommand != "REPLAY_LEGACY_DETECTION" || migrated.pendingBody != body ||
        !journal.ok || row(journal.value, 0) != "TC3" || row(journal.value, 5) != "GM1" || row(journal.value, 6) != body ||
        row(journal.value, 1) != "127.0.0.1:5000\ttest") { return false; }

    val map = "1\t1\t1\t0\t0\t0\t0\t-1000\t-1000\t1000\t1000\t1000000\t0";
    val data = "42\tLegacy\t3\t0\t" + map + "\r90\t10\t1\t1\t2";
    val key = sha256("127.0.0.1\t5000\ttest\t");
    val checksum = sha256(data);
    if (!key.ok || !checksum.ok ||
        !writeText("client.map", "CM1\t" + key.value + "\t" + checksum.value + "\r" + data).ok) { return false; }
    val reopened = Session(config);
    loadSession(reopened);
    if (reopened.pendingCommand != "REPLAY_LEGACY_DETECTION" || reopened.pendingBody != body ||
        reopened.cachedSnapshot || reopened.points != "") { return false; }
    if (!writeText("client.state", "TC2\n127.0.0.1:5000\ttest\n19\n42\nADD_DETECTION\n" + body).ok) { return false; }
    val second = Session(config);
    loadSession(second);
    return !second.locked && second.pendingCommand == "REPLAY_LEGACY_DETECTION" && second.pendingBody == body;
}

fun main() {
    val snapshot = testSnapshot();
    val members = testMembers();
    val journal = testJournal();
    val timeout = testTimeout();
    if (!snapshot) { println("FAIL snapshot"); }
    if (!members) { println("FAIL members"); }
    if (!journal) { println("FAIL journal"); }
    if (!timeout) { println("FAIL timeout"); }
    val legacy = testLegacyJournal();
    if (!legacy) { println("FAIL legacy journal"); }
    if (snapshot && members && journal && timeout && legacy) { println("SESSION PASS 5"); }
}
