// Tactical client window, controls and map.
class ClientView {
    var output: String = "";
    var page: Int = 0;
    var plotPage: Int = 0;
    var plotNote: String = "";
    var connecting: Bool = false;
    var restoringGroup: String = "";
    var showingMembers: Bool = false;
    var showingMap: Bool = true;
    var plottedGroup: String = "";
    var openedGroup: String = "";
    var seenNotice: String = "";
    var displayedText: String = "";
    constructor() {}
}

class AppState {
    val window: WindowRef;
    val session: Session;
    val view: ClientView;
    var positionMode: String = "MANUAL";
    val manualPosition: GeoPosition;
    val lastGnssPosition: GeoPosition;
    var positionState: String = "NONE";
    var positionError: String = "";
    var generation: Int = 0;
    var fixPending: Bool = false;
    var timerPending: Bool = false;
    var metresPerDivision: Int = 1;
    var heading: String = "";
    var currentTicket: Int = 0;
    var nextTicket: Int = 0;

    constructor(window: WindowRef, session: Session) {
        this.manualPosition = GeoPosition();
        this.lastGnssPosition = GeoPosition();
        this.window = window;
        this.session = session;
        this.view = ClientView();
    }
}

fun input(state: AppState, id: Int): String {
    val value = getText(state.window, id); if (value.ok) { return value.value; } return "";
}

fun accessProgress(state: AppState): String {
    if (state.view.connecting || state.session.status == "CONNECTING") { return "Подключение к серверу..."; }
    if (state.session.active == "HELLO") { return "Проверка данных для входа..."; }
    if (state.session.active == "CREATE_GROUP") { return "Создание группы..."; }
    if (state.session.active == "JOIN_GROUP") { return "Вступление в группу..."; }
    if (state.session.active == "OPEN_GROUP") {
        if (state.session.group == state.view.restoringGroup) { return "Восстановление группы " + state.session.group + "..."; }
        return "Открытие группы " + state.session.group + "...";
    }
    return "";
}

fun mapHeader(state: AppState): String {
    if (state.session.group == "") { return "Создайте группу или вступите в неё\n"; }
    var title = state.session.title;
    if (title == "") { title = "Группа " + state.session.group; }
    var status = "Подключитесь для загрузки карты";
    if (state.session.active == "OPEN_GROUP" || state.session.active == "SYNC") { status = "Загрузка карты..."; }
    if (state.session.map != "") {
        var source = "Последняя полученная карта";
        if (state.session.cachedSnapshot) { source = "Сохранённая копия карты"; }
        if (!state.session.subscribed || state.session.stale) {
            if (state.session.active == "OPEN_GROUP" || state.session.active == "SYNC") { status = status + "\n" + source; }
            else {
                if (state.session.status != "ONLINE") { status = "Нет связи / " + source; }
                else { status = "Данные устарели / " + source; }
            }
        } else {
            if (state.session.points == "") { status = "На карте группы пока нет точек"; }
            else { status = "Карта обновлена"; }
        }
    }
    return title + "\n" + status + "\n";
}

fun displayPage(state: AppState) {
    val progress = accessProgress(state);
    if (progress != "") {
        setWindowText(state, positionStatus(state) + mapHeader(state) + progress + "\n" + state.view.plotNote);
        return;
    }
    val total = count(state.view.output, "\n");
    if (state.view.page * 3 >= total) { state.view.page = 0; }
    var end = state.view.page * 3 + 3; if (end > total) { end = total; }
    var plot = state.view.plotNote;
    if (plot != "") { plot = plot + "\n"; }
    var footer = "";
    if (total > 3) {
        footer = "\nТекст " + formatInt(state.view.page + 1) + "/" + formatInt((total + 2) / 3);
    }
    setWindowText(state, positionStatus(state) + mapHeader(state) + plot + groupActionSummary(state) +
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
    show(state, "Подключение к " + endpoint(state.session) + "...");
    connectSession(state.session);
    state.view.connecting = false;
}

fun sessionMessage(session: Session): String {
    if (session.storageWarning != "") { return session.storageWarning; }
    if (session.status == "AUTH_FAILED") { return "Проверьте данные для входа на сервер."; }
    if (session.lastOutcome == "ACK" && session.notice == "Сохранено " + session.lastCommand) {
        if (session.lastCommand == "CREATE_INVITE") {
            return "Приглашение " + field(session.lastResult, 2) + "\n" + field(session.lastResult, 6);
        }
        if (session.lastCommand == "CREATE_GROUP") { return "Группа создана."; }
        if (session.lastCommand == "JOIN_GROUP") { return "Вы вступили в группу."; }
        if (session.lastCommand == "ADD_DETECTION" || session.lastCommand == "REPLAY_LEGACY_DETECTION") {
            return "Подтверждена точка " + field(session.lastResult, 3) + ".";
        }
        if (session.lastCommand == "UPDATE_GROUP") { return "Группа переименована."; }
        if (session.lastCommand == "REVOKE_INVITE") {
            return "Приглашение " + field(session.lastResult, 2) + " отозвано.";
        }
        if (session.lastCommand == "LEAVE_GROUP") { return "Вы вышли из группы."; }
        if (session.lastCommand == "CLOSE_GROUP") { return "Группа закрыта."; }
    }
    if (session.canDiscard && session.notice != "") {
        return session.notice + "\nЧтобы сбросить отказ, введите \"сбросить\".";
    }
    return session.notice;
}

fun submitGroupForm(state: AppState, text: String, join: Bool) {
    if (state.session.active != "") {
        if (accessProgress(state) == "") { show(state, "Дождитесь ответа на текущий запрос."); }
        return;
    }
    if (state.session.status != "ONLINE") { show(state, "Подключитесь к серверу."); return; }
    if (join) { joinGroup(state.session, text); }
    else { createGroup(state.session, text); }
}

fun groupActionSummary(state: AppState): String {
    if (state.session.closed) { return "Карта доступна для просмотра\n"; }
    return "";
}

fun memberRoleName(role: String): String {
    if (role == "1") { return "Владелец"; }
    if (role == "2") { return "Участник"; }
    return "Неизвестная роль";
}

fun showMembers(state: AppState) {
    val session = state.session;
    var text = "Участники"; var i = 0; var shown = 0;
    val total = count(session.members, "\n");
    while (i < total) {
        val member = row(session.members, i);
        if (field(member, 4) == "") {
            text = text + "\n" + field(member, 1) + " - " + memberRoleName(field(member, 2));
            if (field(member, 0) == session.participant) { text = text + " (вы)"; }
            shown = shown + 1;
        }
        i = i + 1;
    }
    if (shown == 0) {
        if (session.membersVersion == "") { text = "Загрузка списка участников..."; }
        else { text = text + "\nНет активных участников."; }
    }
    state.view.showingMembers = true;
    state.view.showingMap = false;
    setOutput(state, text);
}

fun openMembers(state: AppState) {
    if (!state.session.subscribed) { show(state, "Сначала откройте группу."); return; }
    showMembers(state);
    refreshMembers(state.session);
}

fun allowGroupAction(state: AppState, command: String): Bool {
    val session = state.session;
    if (!session.subscribed || session.stale || session.closed) {
        show(state, "Откройте группу с правом изменений."); return false;
    }
    if (session.role == "") { show(state, "Нажмите \"Участники\", чтобы обновить свою роль."); return false; }
    if (command == "LEAVE_GROUP") {
        if (session.role == "2") { return true; }
        show(state, "Владелец может закрыть группу командой \"закрыть\"."); return false;
    }
    if (session.role == "1") { return true; }
    show(state, "Это действие доступно владельцу группы."); return false;
}

fun groupCommand(state: AppState, command: String) {
    if (allowGroupAction(state, command)) { timedMutation(state.session, command, ""); }
}

fun renameFromScreen(state: AppState, name: String) {
    if (!allowGroupAction(state, "UPDATE_GROUP")) { return; }
    if (name == "" || !validateField(name, 128).ok) {
        show(state, "Введите новое название группы (до 128 байт)."); return;
    }
    renameGroup(state.session, name);
}

fun revokeFromScreen(state: AppState, id: String) {
    if (!allowGroupAction(state, "REVOKE_INVITE")) { return; }
    if (!positive(id)) { show(state, "Введите номер приглашения."); return; }
    revokeInvite(state.session, id);
}

fun mapCoordinates(state: AppState): String {
    var text = "";
    var i = state.view.plotPage * 256;
    val end = i + 256;
    while (i < end) {
        val point = row(state.session.points, i);
        if (point == "") { return text; }
        text = append(text, "Точка " + field(point, 0) + " / " + degrees(number(field(point, 3))) + ", " + degrees(number(field(point, 4))));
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

fun refreshView(state: AppState) {
    val session = state.session;
    if (state.view.plottedGroup != session.group) {
        state.view.plottedGroup = session.group;
        state.view.plotPage = 0;
        state.view.showingMembers = false;
        state.view.showingMap = true;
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
            setOutput(state, "Восстановлена группа " + session.group + "\n" + mapCoordinates(state));
        } else { setOutput(state, mapCoordinates(state)); }
        return;
    }
    if (changed && message != "") { show(state, message); return; }
    if (state.view.showingMembers) { showMembers(state); return; }
    if (redraw && state.view.showingMap) { setOutput(state, mapCoordinates(state)); return; }
    displayPage(state);
}

fun handleGroupCommand(state: AppState) {
    val text = input(state, 1);
    val action = getField(text, " ", 0);
    if (!action.ok) { return; }
    val argument = slice(text, " ", 1, count(text, " "));
    if (action.value == "открыть") {
        if (positive(argument)) { openGroup(state.session, argument); }
        else { show(state, "Введите номер группы."); }
        return;
    }
    if (action.value == "переименовать") { renameFromScreen(state, argument); return; }
    if (action.value == "отозвать") { revokeFromScreen(state, argument); return; }
    if (action.value == "выйти") { groupCommand(state, "LEAVE_GROUP"); return; }
    if (action.value == "закрыть") { groupCommand(state, "CLOSE_GROUP"); return; }
    if (action.value == "сбросить") { discardOperation(state.session); return; }
    if (action.value == "повторить") { retryOperation(state.session); return; }
    if (action.value == "обновить") { synchronize(state.session); return; }
    show(state, "открыть, переименовать, отозвать, выйти, закрыть, обновить, повторить, сбросить, дальше");
}

fun handleButton(state: AppState, buttonId: Int) {
    if (buttonId == 11 && input(state, 1) == "дальше") {
        state.view.page = state.view.page + 1;
        displayPage(state);
        return;
    }
    if (buttonId == 30) { switchPositionMode(state); return; }
    if (buttonId == 33) { applyManualPosition(state, input(state, 31), input(state, 32)); return; }
    if (buttonId == 14) { cycleMapScale(state); return; }
    if (buttonId == 13) {
        if (row(state.session.points, 256) != "") {
            state.view.plotPage = state.view.plotPage + 1;
            render(state);
        }
        return;
    }
    if (buttonId == 2) { connectFromScreen(state); return; }
    if (state.session.locked) { return; }
    state.session.notice = "";
    state.view.seenNotice = "";
    if (buttonId == 3) { submitGroupForm(state, input(state, 15), false); }
    if (buttonId == 4) { submitGroupForm(state, input(state, 16), true); }
    if (buttonId == 7) { openMembers(state); }
    if (buttonId == 8) { groupCommand(state, "CREATE_INVITE"); }
    if (buttonId == 11) { handleGroupCommand(state); }
}

fun main() {
    val config = readText("client.conf");
    if (!config.ok) { println("Не удалось прочитать client.conf."); return; }
    if (count(field(find(config.value, "stable_id"), 1), "\n") > 1 ||
        !validateField(field(find(config.value, "stable_id"), 1), 256).ok ||
        field(find(config.value, "stable_id"), 1) == "" ||
        !validateField(field(find(config.value, "display_name"), 1), 128).ok ||
        field(find(config.value, "display_name"), 1) == "" || field(find(config.value, "credential"), 1) == "") {
        println("Проверьте данные клиента в client.conf."); return;
    }
    val window = openWindow("Общая карта");
    if (!window.ok) { println("Не удалось открыть окно карты."); return; }
    val session = Session(config.value);
    loadSession(session);
    val state = AppState(window.value, session);
    addButton(state.window, 2, "Подключиться");
    addTextInput(state.window, 15);
    addButton(state.window, 3, "Создать группу");
    addTextInput(state.window, 16);
    addButton(state.window, 4, "Вступить");
    addButton(state.window, 7, "Участники");
    addButton(state.window, 8, "Пригласить");
    addTextInput(state.window, 1);
    addButton(state.window, 11, "Выполнить");
    addButton(state.window, 30, "Источник");
    addTextInput(state.window, 31);
    addTextInput(state.window, 32);
    addButton(state.window, 33, "Применить");
    addButton(state.window, 14, "Масштаб");
    addButton(state.window, 13, "Страница карты");
    if (session.group == "") { session.notice = "Подключитесь и создайте группу или вступите по приглашению."; }
    else { session.notice = "Подключитесь, чтобы открыть последнюю группу."; }
    plotMap(state);
    refreshView(state);
    bindAppState(state);
    if (!setAppTimer(1000).ok) { show(state, "Таймер недоступен"); }
    println("GM2 CLIENT READY");
}

// As in the GM2 server, reserve the ticket within the first GVM quantum.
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
    if (buttonId == 30) { pollPosition(state); }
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
        scheduleReconnect(state.session, "Соединение закрыто.");
        refreshView(state);
    }
    state.currentTicket = (ticket + 1) % 2147483647;
}

fun onAppTimer(state: AppState, nowMs: String) {
    if (state.timerPending) { return; }
    state.timerPending = true;
    val heading = getDeviceHeading();
    val ticket = state.nextTicket;
    state.nextTicket = (ticket + 1) % 2147483647;
    waitTurn(state, ticket);
    if (acceptHeading(state, heading.ok, heading.value)) { plotMap(state); }
    val time = parseInt(nowMs);
    if (time.ok) { tickSession(state.session, time.value); }
    else {
        // Keep the session's wrapping Int clock after 24 days of uptime.
        var next = state.session.lastTick;
        if (next < 0) { next = 0; }
        if (next > 2147482647) { next = next - 2147482648; }
        else { next = next + 1000; }
        tickSession(state.session, next);
    }
    refreshView(state);
    state.currentTicket = (ticket + 1) % 2147483647;
    pollPosition(state);
    state.timerPending = false;
}
