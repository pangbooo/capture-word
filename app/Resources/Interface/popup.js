const send = (command, data = {}) => window.webkit.messageHandlers.captureWord.postMessage({ command, data });
const result = document.querySelector("#result");
const status = document.querySelector("#status");
const open = document.querySelector("#open");
const close = document.querySelector("#close");
const permissions = document.querySelector("#permissions");
const screenRecording = document.querySelector("#screen-recording");
const subtitle = document.querySelector("#subtitle-form");
const text = document.querySelector("#subtitle-text");
const confirm = document.querySelector("#confirm");
let current;
window.captureWordReceive = (event, payload) => {
    if (event !== "popup") return;
    current = payload;
    const editing = typeof payload.subtitle === "string";
    result.textContent = payload.message ?? "";
    status.textContent = payload.status ?? "";
    status.parentElement.hidden = editing || (!payload.status && !payload.id);
    close.hidden = editing;
    open.hidden = !payload.id;
    permissions.hidden = !payload.permission;
    screenRecording.hidden = payload.permission !== "screenRecording";
    subtitle.hidden = !editing;
    text.value = payload.subtitle ?? "";
    confirm.disabled = !text.value.trim();
    if (editing) {
        text.focus();
        send("subtitleReady", { token: payload.token });
    }
};
open.addEventListener("click", () => {
    if (current?.id) send("detail", { id: current.id });
});
screenRecording.addEventListener("click", () => send("screenRecording"));
document.querySelector("#accessibility").addEventListener("click", () => send("accessibility"));
close.addEventListener("click", () => send("close"));
document.querySelector("#subtitle-cancel").addEventListener("click", () => send("close"));
text.addEventListener("input", () => { confirm.disabled = !text.value.trim(); });
subtitle.addEventListener("submit", event => {
    event.preventDefault();
    if (!subtitle.hidden && !confirm.disabled && text.value.trim()) {
        send("confirmSubtitle", { token: current.token, text: text.value });
        confirm.disabled = true;
    }
});
document.addEventListener("keydown", event => {
    if (event.key === "Escape") send("close");
    if (event.key === "Enter" && (event.metaKey || event.ctrlKey) && !subtitle.hidden) {
        event.preventDefault();
        subtitle.requestSubmit(confirm);
    }
});
send("ready");
