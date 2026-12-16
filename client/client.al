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
    var showingMap: Bool = true;
    var plottedGroup: String = "";
    var openedGroup: String = "";
    var seenNotice: String = "";
    var displayedText: String = "";
    var previewGroup: String = "";
    var previewMap: String = "";
    var previewX: Int = 0;
    var previewY: Int = 0;
    var previewAzimuth: Int = 0;
    var previewDistance: Int = 0;
    var previewCaptured: String = "";
    val photo: PhotoScreen;

    constructor() { this.photo = PhotoScreen(); }
}

class AppState {
    val window: WindowRef;
    val session: Session;
    val view: ClientView;
    var currentTicket: Int = 0;
    var nextTicket: Int = 0;

    constructor(window: WindowRef, session: Session) {
        this.window = window;
        this.session = session;
        this.view = ClientView();
    }
}

fun input(state: AppState, id: Int): String {
    val value = getText(state.window, id); if (value.ok) { return value.value; } return "";
}

fun accessProgress(state: AppState): String {
    if (state.view.connecting || state.session.status == "CONNECTING") { return "Connecting to server..."; }
    if (state.session.active == "HELLO") { return "Connected to server. Waiting for sign-in."; }
    if (state.session.active == "CREATE_GROUP") { return "Creating group. Waiting for server."; }
    if (state.session.active == "JOIN_GROUP") { return "Joining group. Waiting for server."; }
    if (state.session.active == "OPEN_GROUP") {
        if (state.session.group == state.view.restoringGroup) { return "Restoring last group #" + state.session.group + "..."; }
        return "Opening group #" + state.session.group + "...";
    }
    return "";
}

fun pointStatus(state: AppState): String {
    val session = state.session;
    if (session.active == "ADD_DETECTION") { return "Point: waiting for server\n"; }
    if (hasPointPreview(state)) {
        if (state.view.previewCaptured != "") { return "Sample: selected point ready\n"; }
        return "Point: preview ready\n";
    }
    if (session.lastCommand != "ADD_DETECTION") { return ""; }
    if (session.lastOutcome == "ACK" && field(session.lastResult, 0) == session.group) { return "Point: saved\n"; }
    if (session.pendingCommand != "ADD_DETECTION" || field(session.pendingBody, 0) != session.group) { return ""; }
    if (session.lastOutcome == "NOT_SAVED") { return "Point: rejected\n"; }
    return "Point: outcome unknown\n";
}

fun mapHeader(state: AppState): String {
    if (state.session.group == "") { return "Choose a group\n"; }
    var title = state.session.title;
    if (title == "") { title = "Group #" + state.session.group; }
    var status = "Connect or synchronize to load map";
    if (state.session.active == "OPEN_GROUP" || state.session.active == "SYNC") { status = "Loading map..."; }
    if (state.session.map != "") {
        var source = "Last confirmed map";
        if (state.session.cachedSnapshot) { source = "Last saved snapshot"; }
        if (!state.session.subscribed || state.session.stale) {
            if (state.session.active == "OPEN_GROUP" || state.session.active == "SYNC") { status = status + "\n" + source; }
            else {
                if (state.session.status != "ONLINE") { status = "Offline | " + source; }
                else { status = "Out of date | " + source; }
            }
        } else {
            if (state.session.points == "") { status = "Group map is empty"; }
            else { status = "Map up to date"; }
        }
    }
    return title + "\n" + status + "\n";
}

fun displayPage(state: AppState) {
    val progress = accessProgress(state);
    if (progress != "") {
        setWindowText(state, mapHeader(state) + progress + "\n" + pointStatus(state) + state.view.plotNote);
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
    setWindowText(state, mapHeader(state) + pointStatus(state) + plot + groupActionSummary(state) +
        slice(state.view.output, "\n", state.view.page * 3, end) + footer);
}
fun setOutput(state: AppState, message: String) {
    if (state.view.output != message) {
        state.view.output = message;
        state.view.page = 0;
    }
    displayPage(state);
}

fun show(state: AppState, message: String) {
    state.view.showingMembers = false;
    state.view.showingMap = false;
    setOutput(state, message);
}

fun setWindowText(state: AppState, text: String) {
    if (state.view.displayedText != text && setText(state.window, text).ok) {
        state.view.displayedText = text;
    }
}

fun connectFromScreen(state: AppState) {
    if (state.session.locked) { return; }
    state.view.connecting = true;
    state.view.restoringGroup = state.session.group;
    show(state, "Connecting to " + endpoint(state.session) + "...");
    connectSession(state.session);
    state.view.connecting = false;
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

fun sessionMessage(session: Session): String {
    if (session.storageWarning != "") { return session.storageWarning; }
    if (session.status == "AUTH_FAILED") { return "Sign-in failed. Check this client's credentials."; }
    if (session.notice == "Group access ended.") {
        return "Group access ended. Create a group or enter an invitation.";
    }
    if (session.lastOutcome == "ACK" && session.notice == "Saved: " + session.lastCommand) {
        if (session.lastCommand == "CREATE_INVITE") {
            return "Invitation ID: " + field(session.lastResult, 2) + "\n" + field(session.lastResult, 6);
        }
        if (session.lastCommand == "ADD_DETECTION") { return "Point ID: " + field(session.lastResult, 3); }
        if (session.lastCommand == "UPDATE_GROUP") { return "Group renamed."; }
        if (session.lastCommand == "REVOKE_INVITE") {
            return "Revoked invitation #" + field(session.lastResult, 2) + ".";
        }
        if (session.lastCommand == "LEAVE_GROUP") { return "Left the group."; }
        if (session.lastCommand == "CLOSE_GROUP") { return "Group closed."; }
    }
    if (session.lastOutcome == "NOT_SAVED" && session.notice == field(session.lastResult, 0) + " / NOT_SAVED") {
        return accessErrorReason(field(session.lastResult, 0)) + "\nUse 'discard' to edit and submit again.";
    }
    if (session.notice == "Connected.") { return "Signed in. Server time: " + session.serverTime; }
    return session.notice;
}

fun submitGroupForm(state: AppState, text: String, join: Bool) {
    if (state.session.active != "") {
        if (accessProgress(state) == "") { show(state, "Wait for the current request to finish."); }
        return;
    }
    if (state.session.status != "ONLINE") { show(state, "Connect to the server first."); return; }
    if (join) { joinGroup(state.session, text); }
    else { createGroup(state.session, text); }
}

fun groupActionSummary(state: AppState): String {
    if (state.session.group != "" && state.session.closed) { return "Map is read only\n"; }
    if (!state.session.subscribed) { return ""; }
    val role = state.session.role;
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
    val session = state.session;
    var text = "Members:"; var i = 0; var shown = 0;
    val total = count(session.members, "\n");
    while (i < total) {
        val member = row(session.members, i);
        if (field(member, 4) == "") {
            text = text + "\n" + field(member, 1) + " - " + memberRoleName(field(member, 2));
            if (field(member, 0) == session.participant) { text = text + " (you)"; }
            shown = shown + 1;
        }
        i = i + 1;
    }
    if (shown == 0) {
        if (session.membersVersion == "") { text = "Loading members..."; }
        else { text = text + "\nNo active members."; }
    }
    state.view.showingMembers = true;
    state.view.showingMap = false;
    setOutput(state, text);
}

fun openMembers(state: AppState) {
    if (!state.session.subscribed) { show(state, "Open a group first."); return; }
    showMembers(state);
    refreshMembers(state.session);
}

fun allowGroupAction(state: AppState, command: String): Bool {
    val session = state.session;
    if (!session.subscribed || session.stale || session.closed) {
        show(state, "Open a writable group first."); return false;
    }
    if (session.role == "") { show(state, "Open Members to reload your group role."); return false; }
    if (command == "LEAVE_GROUP") {
        if (session.role == "2") { return true; }
        show(state, "The owner can close the group."); return false;
    }
    if (session.role == "1") { return true; }
    show(state, "This action is available to the group owner."); return false;
}

fun groupCommand(state: AppState, command: String) {
    if (allowGroupAction(state, command)) { timedMutation(state.session, command, ""); }
}

fun renameFromScreen(state: AppState, name: String) {
    if (!allowGroupAction(state, "UPDATE_GROUP")) { return; }
    if (name == "" || !validateField(name, 128).ok) {
        show(state, "Enter a new group name (up to 128 bytes)."); return;
    }
    renameGroup(state.session, name);
}

fun revokeFromScreen(state: AppState, id: String) {
    if (!allowGroupAction(state, "REVOKE_INVITE")) { return; }
    if (!positive(id)) { show(state, "Enter the invitation ID."); return; }
    revokeInvite(state.session, id);
}

fun mapCoordinates(state: AppState): String {
    var text = "";
    var i = state.view.plotPage * 256;
    val end = i + 256;
    while (i < end) {
        val point = row(state.session.points, i);
        if (point == "") { return text; }
        text = append(text, "#" + field(point, 0) + ": " + field(point, 3) + ", " + field(point, 4) + " mm");
        i = i + 1;
    }
    return text;
}

fun render(state: AppState) {
    state.view.showingMembers = false;
    state.view.showingMap = true;
    plotMap(state);
    setOutput(state, mapCoordinates(state));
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
    val total = count(state.session.points, "\n");
    val pages = (total + 255) / 256;
    if (state.view.plotPage >= pages) { state.view.plotPage = 0; }
    if (!background.ok) { state.view.plotNote = "Map asset unavailable"; return; }
    if (state.session.map == "" || state.session.group == "") { state.view.plotNote = ""; return; }
    val minX = parseInt(field(state.session.map, 7)); val minY = parseInt(field(state.session.map, 8));
    val maxX = parseInt(field(state.session.map, 9)); val maxY = parseInt(field(state.session.map, 10));
    if (!minX.ok || !minY.ok || !maxX.ok || !maxY.ok) { state.view.plotNote = "Invalid map bounds"; return; }
    var left = minX.value; var bottom = minY.value; var right = maxX.value; var top = maxY.value;
    if (!supportedMapBounds(left, bottom, right, top)) { state.view.plotNote = "Unsupported map bounds"; return; }
    val preview = hasPointPreview(state);
    val fit = state.view.zoomPoints && (total > 0 || preview);
    if (fit) {
        left = 1000000; bottom = 1000000; right = -1000000; top = -1000000;
        var index = 0;
        while (index < total) {
            val point = row(state.session.points, index); val x = number(field(point, 3)); val y = number(field(point, 4));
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
        val point = row(state.session.points, i);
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

fun clearPointPreview(state: AppState) {
    state.view.previewGroup = "";
    state.view.previewCaptured = "";
    clearPhotoResult(state);
}

fun refreshView(state: AppState) {
    val session = state.session;
    if (state.view.plottedGroup != session.group) {
        state.view.plottedGroup = session.group;
        state.view.plotPage = 0;
        state.view.zoomPoints = false;
        state.view.showingMembers = false;
        state.view.showingMap = true;
        clearPointPreview(state);
        session.mapDirty = true;
    }
    if (state.view.previewGroup != "" && !hasPointPreview(state)) {
        clearPointPreview(state);
        state.view.showingMap = !state.view.showingMembers;
        session.mapDirty = true;
    }

    val redraw = session.mapDirty;
    if (redraw) { session.mapDirty = false; plotMap(state); }
    val message = sessionMessage(session);
    val changed = state.view.seenNotice != message;
    state.view.seenNotice = message;
    if (!session.subscribed) { state.view.openedGroup = ""; }
    if (session.subscribed && !session.stale && session.group != state.view.openedGroup) {
        state.view.openedGroup = session.group;
        state.view.showingMap = true;
        if (session.group == state.view.restoringGroup) {
            state.view.restoringGroup = "";
            setOutput(state, "Restored last group #" + session.group + "\n" + mapCoordinates(state));
        } else { setOutput(state, mapCoordinates(state)); }
        return;
    }
    if (changed && message != "") { show(state, message); return; }
    if (state.view.showingMembers) { showMembers(state); return; }
    if (redraw && state.view.showingMap) { setOutput(state, mapCoordinates(state)); return; }
    displayPage(state);
}

fun handleButton(state: AppState, buttonId: Int) {
    if (buttonId == 12) { state.view.page = state.view.page + 1; displayPage(state); return; }
    state.session.notice = "";
    state.view.seenNotice = "";
    if ((buttonId == 13 || buttonId == 14) && state.session.map == "") { return; }
    if (buttonId == 13) {
        state.view.showingMembers = false;
        state.view.plotPage = state.view.plotPage + 1; render(state); return;
    }
    if (buttonId == 14) {
        state.view.showingMembers = false; state.view.zoomPoints = !state.view.zoomPoints; render(state); return;
    }
    if (buttonId == 2) { connectFromScreen(state); return; }
    if (state.session.locked) { return; }
    if (buttonId == 11) {
        val text = input(state, 1); val action = getField(text, " ", 0);
        if (!action.ok) { return; }
        if (action.value == "next") { state.view.page = state.view.page + 1; displayPage(state); return; }
        if (action.value == "open") {
            val group = getField(text, " ", 1);
            if (group.ok && compareUnsigned(group.value, "0").ok && compareUnsigned(group.value, "0").value > 0) {
                openGroup(state.session, group.value);
            }
            return;
        }
        if (action.value == "detect") { addDetection(state, text); return; }
        if (action.value == "rename") { renameFromScreen(state, slice(text, " ", 1, count(text, " "))); return; }
        if (action.value == "revoke") { revokeFromScreen(state, slice(text, " ", 1, count(text, " "))); return; }
        if (action.value == "members") { handleButton(state, 7); return; }
        if (action.value == "invite") { handleButton(state, 8); return; }
        if (action.value == "leave") { handleButton(state, 9); return; }
        if (action.value == "close") { handleButton(state, 10); return; }
        if (action.value == "discard") { discardOperation(state.session); return; }
        if (action.value == "retry") { retryOperation(state.session); return; }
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
    if (buttonId == 5) { retryOperation(state.session); return; }
    if (buttonId == 6) { synchronize(state.session); return; }
    if (buttonId == 7) { openMembers(state); }
    if (buttonId == 8) { groupCommand(state, "CREATE_INVITE"); }
    if (buttonId == 9) { groupCommand(state, "LEAVE_GROUP"); }
    if (buttonId == 10) { groupCommand(state, "CLOSE_GROUP"); }
    if (buttonId == 18) { renameFromScreen(state, input(state, 17)); }
    if (buttonId == 19) { revokeFromScreen(state, input(state, 17)); }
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
    val session = Session(config.value);
    loadSession(session);
    val state = AppState(window.value, session);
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
    if (session.group == "") { session.notice = "Connect, then create or join a group."; }
    else { session.notice = "Connect to restore group #" + session.group + "."; }
    refreshView(state);
    bindAppState(state);
    println("GM1 CLIENT READY");
}

fun canEnterPoint(state: AppState): Bool {
    if (state.session.status != "ONLINE" || !state.session.subscribed || state.session.closed || state.session.stale) {
        show(state, "Open and synchronize a writable group first."); return false;
    }
    if (state.session.pendingCommand != "") {
        show(state, "Resolve the pending operation first."); return false;
    }
    return true;
}

fun hasPointPreview(state: AppState): Bool {
    return state.view.previewGroup != "" && state.view.previewGroup == state.session.group &&
        state.view.previewMap == state.session.map && state.session.subscribed && !state.session.closed;
}

fun cancelPointPreview(state: AppState) {
    val redraw = state.view.previewGroup != "";
    clearPointPreview(state);
    if (redraw) { render(state); }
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
    val minX = parseInt(field(state.session.map, 7)); val minY = parseInt(field(state.session.map, 8));
    val maxX = parseInt(field(state.session.map, 9)); val maxY = parseInt(field(state.session.map, 10));
    if (!minX.ok || !minY.ok || !maxX.ok || !maxY.ok) {
        pointFormError(state, "Map bounds are unavailable."); return false;
    }
    if (!supportedMapBounds(minX.value, minY.value, maxX.value, maxY.value)) {
        pointFormError(state, "This map uses unsupported bounds."); return false;
    }
    if (x < minX.value || x > maxX.value || y < minY.value || y > maxY.value) {
        pointFormError(state, "X and Y must lie within the map bounds."); return false;
    }
    state.view.previewGroup = state.session.group;
    state.view.previewMap = state.session.map;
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
    if (state.session.active != "") { show(state, "Wait for the current request to finish."); return; }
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
    val group = state.session.group;
    val map = state.session.map;
    val x = state.view.previewX; val y = state.view.previewY;
    val azimuth = state.view.previewAzimuth; val distance = state.view.previewDistance;
    state.view.previewGroup = "";
    state.view.previewCaptured = "";
    clearPhotoResult(state);
    plotMap(state);
    if (state.session.group != group || state.session.map != map) { return; }
    if (!canEnterPoint(state)) { return; }
    saveDetection(state.session, x, y, azimuth, distance, captured);
}

// Keep the command entry point for the development viewer.
fun addDetection(state: AppState, text: String) {
    if (!state.session.subscribed || state.session.closed || (count(text, " ") != 5 && count(text, " ") != 6)) {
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
    saveDetection(state.session, x.value, y.value, azimuth.value, distance.value, captured);
}

// As in the GM1 server, reserve the ticket within the first GVM quantum.
// Network, UI and file calls may yield, so the session has one writer at a time.
fun waitTurn(state: AppState, ticket: Int) {
    while (state.currentTicket != ticket) { readText("client.conf"); }
}

fun onButtonClick(state: AppState, buttonId: Int) {
    val ticket = state.nextTicket;
    state.nextTicket = (ticket + 1) % 2147483647;
    waitTurn(state, ticket);
    handleButton(state, buttonId);
    refreshView(state);
    state.currentTicket = (ticket + 1) % 2147483647;
}

fun onMessageReceived(state: AppState, connection: ConnectionRef, text: String) {
    val ticket = state.nextTicket;
    state.nextTicket = (ticket + 1) % 2147483647;
    waitTurn(state, ticket);
    val key = connectionKey(connection);
    if (key.ok && key.value == state.session.connection) {
        val signingIn = state.session.active == "HELLO";
        receiveSession(state.session, text);
        if (signingIn && state.session.status == "ONLINE") { state.view.restoringGroup = state.session.group; }
        refreshView(state);
    }
    state.currentTicket = (ticket + 1) % 2147483647;
}

fun onConnectionClosed(state: AppState, connection: ConnectionRef, reason: Int) {
    val ticket = state.nextTicket;
    state.nextTicket = (ticket + 1) % 2147483647;
    waitTurn(state, ticket);
    val key = connectionKey(connection);
    if (key.ok && key.value == state.session.connection) {
        scheduleReconnect(state.session, "Connection closed.");
        refreshView(state);
    }
    state.currentTicket = (ticket + 1) % 2147483647;
}

// Integration entry point for the future periodic GVM timer.
fun tickClient(state: AppState, nowMs: Int) {
    val ticket = state.nextTicket;
    state.nextTicket = (ticket + 1) % 2147483647;
    waitTurn(state, ticket);
    tickSession(state.session, nowMs);
    refreshView(state);
    state.currentTicket = (ticket + 1) % 2147483647;
}
