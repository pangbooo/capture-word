const send = (command, data = {}) => window.webkit.messageHandlers.captureWord.postMessage({ command, data });
const result = document.querySelector("#result");
const status = document.querySelector("#status");
const open = document.querySelector("#open");
let current;
window.captureWordReceive = (event, payload) => {
    if (event !== "popup") return;
    current = payload;
    result.textContent = payload.message;
    status.textContent = payload.status;
    open.hidden = !payload.id && !payload.permission;
    open.textContent = payload.permission ? "开启权限 ›" : "查看详情 ›";
};
open.addEventListener("click", () => {
    if (!current) return;
    if (current.permission) send("permission");
    else if (current.id) send("detail", { id: current.id });
});
document.querySelector("#close").addEventListener("click", () => send("close"));
document.addEventListener("keydown", event => {
    if (event.key === "Escape") send("close");
});
send("ready");
