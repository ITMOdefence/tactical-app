// Tactical client window, controls and map.
class ClientView {
    var output: String = "";
    var page: Int = 0;
    var plotPage: Int = 0;
    var plotNote: String = "";
    var zoomPoints: Bool = false;
    var connecting: Bool = false;
    var restoringGroup: String = "";
    var showingMembers: Bool = false;
    var savedSnapshot: Bool = false;
    var mapStale: Bool = false;
    var cacheWriting: Bool = false;
    var cacheInvalidated: Bool = false;
    var previewGroup: String = "";
    var previewMap: String = "";
    var previewX: Int = 0;
    var previewY: Int = 0;
    var previewAzimuth: Int = 0;
    var previewDistance: Int = 0;
    var previewCaptured: String = "";
    var pointOutcome: String = "";
    val photo: PhotoScreen;

    constructor() { this.photo = PhotoScreen(); }
}

fun input(state: AppState, id: Int): String {
    val value = getText(state.window, id); if (value.ok) { return value.value; } return "";
}

fun accessProgress(state: AppState): String {
    if (state.active == "HELLO") { return "Connected to server. Waiting for sign-in."; }
    if (state.active == "CREATE_GROUP") { return "Creating group. Waiting for server."; }
    if (state.active == "JOIN_GROUP") { return "Joining group. Waiting for server."; }
    if (state.active == "OPEN_GROUP") {
        if (state.group == state.view.restoringGroup) { return "Restoring last group #" + state.group + "..."; }
        return "Opening group #" + state.group + "...";
    }
    return "";
}

fun showAccessProgress(state: AppState) {
    if (accessProgress(state) != "" || state.active == "SYNC" || state.active == "ADD_DETECTION") {
        displayPage(state);
    }
}

fun pointStatus(state: AppState): String {
    if (state.active == "ADD_DETECTION") { return "Point: waiting for server\n"; }
    if (state.view.pointOutcome != "") { return state.view.pointOutcome + "\n"; }
    val pending = row(state.pending, 1);
    if (row(state.pending, 0) == "ADD_DETECTION" && field(pending, 0) == state.group) {
        if (state.locked) { return "Point: journal unavailable\n"; }
        if (state.editing) { return "Point: writing local journal\n"; }
        return "Point: outcome unknown\n";
    }
    if (hasPointPreview(state)) {
        if (state.view.previewCaptured != "") { return "Sample: selected point ready\n"; }
        return "Point: preview ready\n";
    }
    return "";
}

fun mapHeader(state: AppState): String {
    if (state.group == "") { return "Choose a group\n"; }
    var title = state.title;
    if (title == "") { title = "Group #" + state.group; }
    var status = "Connect or synchronize to load map";
    if (state.active == "OPEN_GROUP" || state.active == "SYNC") { status = "Loading map..."; }
    if (state.map != "") {
        var source = "Last confirmed map";
        if (state.view.savedSnapshot) { source = "Last saved snapshot"; }
        if (!state.ready || state.view.mapStale) {
            if (state.active == "OPEN_GROUP" || state.active == "SYNC") { status = status + "\n" + source; }
            else {
                if (!state.authenticated) { status = "Offline | " + source; }
                else { status = "Out of date | " + source; }
            }
        } else {
            if (state.points == "") { status = "Group map is empty"; }
            else { status = "Map up to date"; }
        }
    }
    return title + "\n" + status + "\n";
}

fun displayPage(state: AppState) {
    val progress = accessProgress(state);
    if (progress != "") {
        setText(state.window, mapHeader(state) + progress + "\n" + pointStatus(state) + state.view.plotNote);
        return;
    }
    val total = count(state.view.output, "\n");
    if (state.view.page * 3 >= total) { state.view.page = 0; }
    var end = state.view.page * 3 + 3; if (end > total) { end = total; }
    var plot = state.view.plotNote;
    if (plot != "") { plot = plot + "\n"; }
    var footer = "";
    if (total > 3) {
        footer = "\nText " + formatInt(state.view.page + 1) + "/" + formatInt((total + 2) / 3);
    }
    setText(state.window, mapHeader(state) + pointStatus(state) + plot + groupActionSummary(state) +
        slice(state.view.output, "\n", state.view.page * 3, end) + footer);
}
fun show(state: AppState, message: String) {
    state.view.showingMembers = false;
    state.view.output = message;
    state.view.page = 0; displayPage(state);
}

fun connectFromScreen(state: AppState) {
    if (state.locked) { return; }
    state.view.connecting = true;
    state.view.restoringGroup = "";
    connectServer(state);
    state.view.connecting = false;
}

fun showSignedIn(state: AppState, serverTime: String) {
    state.view.restoringGroup = state.group;
    show(state, "Signed in. Server time: " + serverTime);
}

fun showGroupOpened(state: AppState) {
    if (state.view.restoringGroup == state.group) {
        state.view.output = "Restored last group #" + state.group + "\n" + state.view.output;
    }
    state.view.restoringGroup = "";
    displayPage(state);
}

fun accessErrorReason(code: String): String {
    if (code == "unauthenticated") { return "Server rejected this client's credentials."; }
    if (code == "invalid_invite") { return "Invitation is invalid or was revoked."; }
    if (code == "membership_inactive" || code == "forbidden") { return "You no longer have access to this group."; }
    if (code == "group_not_found") { return "Group was not found."; }
    if (code == "group_closed") { return "Group is closed."; }
    if (code == "server_busy") { return "Server is busy. Try again shortly."; }
    if (code == "storage_error") { return "Server could not access its storage."; }
    if (code == "invalid_time") { return "Check the device clock."; }
    return "Server rejected the request (" + code + ").";
}

fun showRequestError(state: AppState, command: String, code: String, outcome: String) {
    var action = "";
    if (command == "HELLO") { action = "Sign-in"; }
    if (command == "CREATE_GROUP") { action = "Create group"; }
    if (command == "JOIN_GROUP") { action = "Join group"; }
    if (command == "GET_MEMBERS") { action = "Load members"; }
    if (command == "CREATE_INVITE") { action = "Get invitation"; }
    if (command == "REVOKE_INVITE") { action = "Revoke invitation"; }
    if (command == "UPDATE_GROUP") { action = "Rename group"; }
    if (command == "LEAVE_GROUP") { action = "Leave group"; }
    if (command == "CLOSE_GROUP") { action = "Close group"; }
    if (command == "ADD_DETECTION") {
        action = "Save point";
        if (outcome == "NOT_SAVED") { state.view.pointOutcome = "Point: rejected"; }
        else { state.view.pointOutcome = "Point: outcome unknown"; }
    }
    if (command == "OPEN_GROUP") {
        action = "Open group";
        if (state.view.restoringGroup == state.group) { action = "Restore last group"; }
        state.view.restoringGroup = "";
    }
    if (action == "") {
        show(state, code + " / " + outcome + ". Retry; discard is allowed only after NOT_SAVED.");
        return;
    }
    var text = action + " failed\n" + accessErrorReason(code);
    if (outcome == "NOT_SAVED") { text = text + "\nUse 'discard' to edit and submit again."; }
    if (outcome == "UNKNOWN") { text = text + "\nUse Retry pending op."; }
    show(state, text);
}

fun submitGroupForm(state: AppState, text: String, join: Bool) {
    if (state.active != "") {
        if (accessProgress(state) == "") { show(state, "Wait for the current request to finish."); }
        return;
    }
    if (!state.authenticated) { show(state, "Connect to the server first."); return; }
    if (join) { joinGroup(state, text); }
    else { createGroup(state, text); }
}

fun groupActionSummary(state: AppState): String {
    if (state.group != "" && state.closed) { return "Map is read only\n"; }
    if (!state.ready) { return ""; }
    val role = currentGroupRole(state);
    if (role == "1") { return "Owner | Invitations, rename, close\nGroup field: name or invitation ID\n"; }
    if (role == "2") { return "Member | Leave group\n"; }
    return "Group actions | Waiting for role\n";
}

fun memberRoleName(role: String): String {
    if (role == "1") { return "Owner"; }
    if (role == "2") { return "Member"; }
    return "Unknown role";
}

fun showMembers(state: AppState) {
    var text = "Members:"; var i = 0; var shown = 0;
    val total = count(state.members, "\n");
    while (i < total) {
        val member = row(state.members, i);
        if (field(member, 4) == "") {
            text = text + "\n" + field(member, 1) + " - " + memberRoleName(field(member, 2));
            if (field(member, 0) == state.participantId) { text = text + " (you)"; }
            shown = shown + 1;
        }
        i = i + 1;
    }
    if (shown == 0) { text = text + "\nNo active members."; }
    show(state, text);
    state.view.showingMembers = true;
}

fun openMembers(state: AppState) {
    if (!state.authenticated || !state.ready) { show(state, "Open a group first."); return; }
    if (state.active != "" && state.active != "GET_MEMBERS") {
        show(state, "Wait for the current request."); return;
    }
    if (state.members != "") { showMembers(state); }
    else { show(state, "Loading members..."); state.view.showingMembers = true; }
    if (state.active == "") { requestMembers(state); }
}

fun refreshMembersView(state: AppState) {
    if (state.view.showingMembers) { showMembers(state); }
    else { displayPage(state); }
}

fun showInvitation(state: AppState, id: String, invite: String) {
    show(state, "Invitation ID: " + id + "\n" + invite);
}

fun render(state: AppState) {
    val group = state.group;
    plotMap(state);
    if (group != state.group) { return; }
    if (state.view.showingMembers && state.ready && !state.closed) { showMembers(state); return; }
    var text = "";
    var i = state.view.plotPage * 256;
    val end = i + 256;
    while (i < end) {
        val point = row(state.points, i);
        if (point == "") { show(state, text); return; }
        text = append(text, "#" + field(point, 0) + ": " + field(point, 3) + ", " + field(point, 4) + " mm");
        i = i + 1;
    }
    show(state, text);
}

// Uniform scale in a 576px square: multiplication stays within signed Int.
// IDs and server versions never pass through these bounded coordinate helpers.
fun mapAxis(value: Int, lower: Int, upper: Int, span: Int): Int {
    if (lower < -1000000 || upper > 1000000 || lower >= upper ||
        value < lower || value > upper || span < upper - lower || span > 2000000) { return -1; }
    return (value - lower) * 576 / span + (576 - (upper - lower) * 576 / span) / 2;
}
fun plotMap(state: AppState) {
    // drawImage atomically replaces the background and clears previous markers.
    val background = drawImage(state.window, "tactical-grid.ppm");
    val total = count(state.points, "\n");
    val pages = (total + 255) / 256;
    if (state.view.plotPage >= pages) { state.view.plotPage = 0; }
    if (!background.ok) { state.view.plotNote = "Map asset unavailable"; return; }
    if (state.map == "" || state.group == "") { state.view.plotNote = ""; return; }
    val minX = parseInt(field(state.map, 7)); val minY = parseInt(field(state.map, 8));
    val maxX = parseInt(field(state.map, 9)); val maxY = parseInt(field(state.map, 10));
    if (!minX.ok || !minY.ok || !maxX.ok || !maxY.ok) { state.view.plotNote = "Invalid map bounds"; return; }
    var left = minX.value; var bottom = minY.value; var right = maxX.value; var top = maxY.value;
    if (!supportedMapBounds(left, bottom, right, top)) { state.view.plotNote = "Unsupported map bounds"; return; }
    val preview = hasPointPreview(state);
    val fit = state.view.zoomPoints && (total > 0 || preview);
    if (fit) {
        left = 1000000; bottom = 1000000; right = -1000000; top = -1000000;
        var index = 0;
        while (index < total) {
            val point = row(state.points, index); val x = number(field(point, 3)); val y = number(field(point, 4));
            if (x < left) { left = x; } if (x > right) { right = x; }
            if (y < bottom) { bottom = y; } if (y > top) { top = y; }
            index = index + 1;
        }
        if (preview) {
            if (state.view.previewX < left) { left = state.view.previewX; }
            if (state.view.previewX > right) { right = state.view.previewX; }
            if (state.view.previewY < bottom) { bottom = state.view.previewY; }
            if (state.view.previewY > top) { top = state.view.previewY; }
        }
        left = left - 1000; right = right + 1000; bottom = bottom - 1000; top = top + 1000;
        if (left < -1000000) { left = -1000000; } if (right > 1000000) { right = 1000000; }
        if (bottom < -1000000) { bottom = -1000000; } if (top > 1000000) { top = 1000000; }
    }
    var span = right - left; if (top - bottom > span) { span = top - bottom; }
    if (state.view.zoomPoints && span < 20000) { span = 20000; }
    var i = state.view.plotPage * 256; var end = i + 256; if (end > total) { end = total; }
    var shown = 0;
    while (i < end) {
        val point = row(state.points, i);
        val x = mapAxis(number(field(point, 3)), left, right, span);
        val y = mapAxis(number(field(point, 4)), bottom, top, span);
        if (x >= 0 && y >= 0) {
            val marker = drawMarker(state.window, 584 + x, 752 - y);
            if (!marker.ok) { state.view.plotNote = "Map render failed"; return; }
            shown = shown + 1;
        }
        i = i + 1;
    }
    if (preview) {
        val x = mapAxis(state.view.previewX, left, right, span);
        val y = mapAxis(state.view.previewY, bottom, top, span);
        if (x >= 0 && y >= 0) {
            drawMarker(state.window, 577 + x, 745 - y);
            drawMarker(state.window, 591 + x, 745 - y);
            drawMarker(state.window, 577 + x, 759 - y);
            drawMarker(state.window, 591 + x, 759 - y);
        }
    }
    var scale = formatInt(span / 8) + " mm";
    if (span < 8) { scale = "<1 mm"; }
    var mode = "Bounds";
    if (fit) { mode = "Fit points"; }
    state.view.plotNote = mode + " | Grid " + scale + "\n" + formatInt(total) + " points";
    if (pages > 0) {
        state.view.plotNote = state.view.plotNote + " | Map " + formatInt(state.view.plotPage + 1) +
            "/" + formatInt(pages) + " | " + formatInt(shown) + " shown";
    }
}

fun supportedMapBounds(left: Int, bottom: Int, right: Int, top: Int): Bool {
    return left >= -1000000 && bottom >= -1000000 && right <= 1000000 && top <= 1000000 &&
        left < right && bottom < top;
}

fun resetMapPage(state: AppState) {
    state.view.plotPage = 0;
    state.view.zoomPoints = false;
    state.view.showingMembers = false;
    state.view.previewCaptured = "";
    clearPhotoResult(state);
    plotMap(state);
}

fun showGroupEntry(state: AppState, message: String) {
    state.view.restoringGroup = "";
    resetMapPage(state);
    show(state, message);
}

fun onButtonClick(state: AppState, buttonId: Int) {
    if (state.editing || state.view.connecting) { return; }
    if (buttonId == 12) { state.view.page = state.view.page + 1; displayPage(state); return; }
    if ((buttonId == 13 || buttonId == 14) && state.map == "") { return; }
    if (buttonId == 13) {
        state.view.showingMembers = false;
        state.view.plotPage = state.view.plotPage + 1; render(state); return;
    }
    if (buttonId == 14) {
        state.view.showingMembers = false; state.view.zoomPoints = !state.view.zoomPoints; render(state); return;
    }
    if (buttonId == 2) { connectFromScreen(state); return; }
    if (state.locked) { return; }
    if (buttonId == 11) {
        val text = input(state, 1); val action = getField(text, " ", 0);
        if (!action.ok) { return; }
        if (action.value == "next") { state.view.page = state.view.page + 1; displayPage(state); return; }
        if (action.value == "open" && state.pending == "" && state.active == "") {
            val group = getField(text, " ", 1);
            if (group.ok && compareUnsigned(group.value, "0").ok && compareUnsigned(group.value, "0").value > 0) {
                selectGroup(state, group.value);
            }
            return;
        }
        if (action.value == "detect") { addDetection(state, text); return; }
        if (action.value == "rename") { renameGroup(state, slice(text, " ", 1, count(text, " "))); return; }
        if (action.value == "revoke") { revokeInvite(state, slice(text, " ", 1, count(text, " "))); return; }
        if (action.value == "members") { onButtonClick(state, 7); return; }
        if (action.value == "invite") { onButtonClick(state, 8); return; }
        if (action.value == "leave") { onButtonClick(state, 9); return; }
        if (action.value == "close") { onButtonClick(state, 10); return; }
        if (action.value == "discard" && state.rejected && state.active == "") {
            discardRejectedOperation(state); return;
        }
        if (action.value == "retry") { retryPendingOperation(state); return; }
        if (action.value == "create") {
            submitGroupForm(state, slice(text, " ", 1, count(text, " ")), false); return;
        }
        if (getField(text, ":", 0).ok && getField(text, ":", 0).value == "gonmap1") {
            submitGroupForm(state, text, true); return;
        }
        show(state, "Commands: create NAME | gonmap1:... | members | invite | leave | close | discard"); return;
    }
    if (buttonId == 3) { submitGroupForm(state, input(state, 15), false); return; }
    if (buttonId == 4) { submitGroupForm(state, input(state, 16), true); return; }
    if (buttonId == 5) { retryPendingOperation(state); return; }
    if (buttonId == 6) { synchronizeGroup(state); return; }
    if (buttonId == 7) { openMembers(state); }
    if (buttonId == 8) { runGroupCommand(state, "CREATE_INVITE"); }
    if (buttonId == 9) { runGroupCommand(state, "LEAVE_GROUP"); }
    if (buttonId == 10) { runGroupCommand(state, "CLOSE_GROUP"); }
    if (buttonId == 18) { renameGroup(state, input(state, 17)); }
    if (buttonId == 19) { revokeInvite(state, input(state, 17)); }
    if (buttonId == 24) { previewPointForm(state); }
    if (buttonId == 25) { confirmPointForm(state); }
    if (buttonId == 26) { cancelPointPreview(state); }
    if (buttonId == 27) { nextPhotoScenario(state); }
    if (buttonId == 28) { processPhotoSample(state); }
    if (buttonId == 29) { nextPhotoPoint(state); }
}

fun main() {
    val config = readText("client.conf");
    if (!config.ok) { println("Missing client.conf: " + config.errorMessage); return; }
    if (count(field(find(config.value, "stable_id"), 1), "\n") > 1 ||
        !validateField(field(find(config.value, "stable_id"), 1), 256).ok ||
        field(find(config.value, "stable_id"), 1) == "" ||
        !validateField(field(find(config.value, "display_name"), 1), 128).ok ||
        field(find(config.value, "display_name"), 1) == "" || field(find(config.value, "credential"), 1) == "") {
        println("Invalid identity configuration."); return;
    }
    val window = openWindow("Tactical client");
    if (!window.ok) { println(window.errorMessage); return; }
    val state = AppState(window.value, config.value); bindAppState(state);
    restoreJournal(state);
    restoreMapSnapshot(state);
    addTextInput(state.window, 1);
    addButton(state.window, 2, "Connect / reconnect");
    addButton(state.window, 11, "Run advanced command");
    addTextInput(state.window, 15);
    addButton(state.window, 3, "Create group (name above)");
    addTextInput(state.window, 16);
    addButton(state.window, 4, "Join group (invitation above)");
    addButton(state.window, 7, "Members");
    addButton(state.window, 8, "Get invitation");
    addButton(state.window, 6, "Synchronize map");
    addButton(state.window, 13, "Next 256 points");
    addButton(state.window, 14, "Zoom map");
    addButton(state.window, 12, "Next text page");
    addButton(state.window, 5, "Retry pending op");
    addTextInput(state.window, 17);
    addButton(state.window, 18, "Rename group");
    addButton(state.window, 19, "Revoke invite");
    addButton(state.window, 9, "Leave group");
    addButton(state.window, 10, "Close group");
    addTextInput(state.window, 20);
    addTextInput(state.window, 21);
    addTextInput(state.window, 22);
    addTextInput(state.window, 23);
    addButton(state.window, 24, "Preview point");
    addButton(state.window, 25, "Save point");
    addButton(state.window, 26, "Cancel preview");
    addButton(state.window, 27, "Next scenario");
    addButton(state.window, 28, "Process sample");
    addButton(state.window, 29, "Next result");
    if (state.map != "") { render(state); }
    else {
        plotMap(state);
        if (state.locked) { show(state, "Journal unreadable or identity changed. Sending blocked."); }
        else {
            if (state.group != "") { show(state, "Connect to restore group #" + state.group + "."); }
            else { show(state, "Connect, then create or join a group."); }
        }
    }
    println("GM1 CLIENT READY");
}

fun canEnterPoint(state: AppState): Bool {
    if (!state.authenticated || !state.ready || state.closed || state.view.mapStale) {
        show(state, "Open and synchronize a writable group first."); return false;
    }
    if (state.pending != "") {
        show(state, "Resolve the pending operation first."); return false;
    }
    return true;
}

fun hasPointPreview(state: AppState): Bool {
    return state.view.previewGroup != "" && state.view.previewGroup == state.group &&
        state.view.previewMap == state.map && state.ready && !state.closed;
}

fun cancelPointPreview(state: AppState) {
    clearPhotoResult(state);
    state.view.previewCaptured = "";
    if (state.view.previewGroup == "") { return; }
    state.view.previewGroup = "";
    render(state);
}

fun pointFormError(state: AppState, message: String) {
    cancelPointPreview(state);
    show(state, message);
}

fun preparePointPreview(state: AppState, x: Int, y: Int, azimuth: Int, distance: Int, captured: String): Bool {
    if (azimuth < 0 || azimuth > 35999) {
        pointFormError(state, "Azimuth must be between 0 and 35999 cdeg."); return false;
    }
    if (distance < 0 || distance > 1000000) {
        pointFormError(state, "Distance must be between 0 and 1000000 mm."); return false;
    }
    val minX = parseInt(field(state.map, 7)); val minY = parseInt(field(state.map, 8));
    val maxX = parseInt(field(state.map, 9)); val maxY = parseInt(field(state.map, 10));
    if (!minX.ok || !minY.ok || !maxX.ok || !maxY.ok) {
        pointFormError(state, "Map bounds are unavailable."); return false;
    }
    if (!supportedMapBounds(minX.value, minY.value, maxX.value, maxY.value)) {
        pointFormError(state, "This map uses unsupported bounds."); return false;
    }
    if (x < minX.value || x > maxX.value || y < minY.value || y > maxY.value) {
        pointFormError(state, "X and Y must lie within the map bounds."); return false;
    }
    state.view.pointOutcome = "";
    state.view.previewGroup = state.group;
    state.view.previewMap = state.map;
    state.view.previewX = x; state.view.previewY = y;
    state.view.previewAzimuth = azimuth; state.view.previewDistance = distance;
    state.view.previewCaptured = captured;
    plotMap(state);
    return hasPointPreview(state) && state.view.previewCaptured == captured &&
        state.view.previewX == x && state.view.previewY == y;
}

fun previewPointForm(state: AppState) {
    if (!canEnterPoint(state)) { return; }
    val x = parseInt(input(state, 20));
    val y = parseInt(input(state, 21));
    val azimuth = parseInt(input(state, 22));
    val distance = parseInt(input(state, 23));
    if (!x.ok || !y.ok) { pointFormError(state, "Enter integer X and Y in millimeters."); return; }
    if (!azimuth.ok) { pointFormError(state, "Enter an integer azimuth in cdeg."); return; }
    if (!distance.ok) { pointFormError(state, "Enter an integer distance in millimeters."); return; }
    clearPhotoResult(state);
    if (preparePointPreview(state, x.value, y.value, azimuth.value, distance.value, "")) {
        show(state, "Preview: " + formatInt(x.value) + ", " + formatInt(y.value) + " mm\n" +
            "Press Save point to submit.");
    }
}

fun manualFieldsMatchPreview(state: AppState): Bool {
    val x = parseInt(input(state, 20));
    val y = parseInt(input(state, 21));
    val azimuth = parseInt(input(state, 22));
    val distance = parseInt(input(state, 23));
    return x.ok && y.ok && azimuth.ok && distance.ok &&
        x.value == state.view.previewX && y.value == state.view.previewY &&
        azimuth.value == state.view.previewAzimuth && distance.value == state.view.previewDistance;
}

fun confirmPointForm(state: AppState) {
    if (!canEnterPoint(state)) { return; }
    if (state.active != "") { show(state, "Wait for the current request to finish."); return; }
    if (!hasPointPreview(state)) { show(state, "Preview or select a point first."); return; }
    var captured = state.view.previewCaptured;
    if (captured == "" && !manualFieldsMatchPreview(state)) {
        pointFormError(state, "Fields changed. Preview the point again."); return;
    }
    if (captured == "") {
        val time = unixTimeMs();
        if (!time.ok) { show(state, "Device time unavailable."); return; }
        captured = time.value;
    }
    val group = state.group;
    val map = state.map;
    val x = state.view.previewX; val y = state.view.previewY;
    val azimuth = state.view.previewAzimuth; val distance = state.view.previewDistance;
    state.view.previewGroup = "";
    state.view.previewCaptured = "";
    clearPhotoResult(state);
    plotMap(state);
    if (state.group != group || state.map != map) { return; }
    if (!canEnterPoint(state)) { return; }
    saveDetection(state, x, y, azimuth, distance, captured);
}

// Keep the command entry point for the development viewer.
fun addDetection(state: AppState, text: String) {
    if (!state.ready || state.closed || (count(text, " ") != 5 && count(text, " ") != 6)) {
        show(state, "detect Xmm Ymm AZIMUTHcdeg DISTANCEmm [CAPTUREDms] (open group only)"); return;
    }
    val x = parseInt(getField(text, " ", 1).value); val y = parseInt(getField(text, " ", 2).value);
    val azimuth = parseInt(getField(text, " ", 3).value); val distance = parseInt(getField(text, " ", 4).value);
    var captured = "";
    if (count(text, " ") == 6) { captured = getField(text, " ", 5).value; }
    else {
        val time = unixTimeMs();
        if (!time.ok) { show(state, "Device time unavailable."); return; }
        captured = time.value;
    }
    if (!x.ok || !y.ok || !azimuth.ok || !distance.ok || !compareUnsigned(captured, "0").ok) {
        show(state, "Invalid measurement."); return;
    }
    saveDetection(state, x.value, y.value, azimuth.value, distance.value, captured);
}
