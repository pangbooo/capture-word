const element = id => document.getElementById(id);
const native = (command, data = {}) => window.webkit.messageHandlers.captureWord.postMessage({ command, data });
const dictionary = { automatic: "自动识别", en: "英语", ja: "日语", zh: "中文" };
const icons = {
    bookmark: '<path d="M4 2h8v12l-4-3-4 3Z"/>',
    folder: '<path d="M1.5 13V3.5h5l1.5 2h6.5V13Z"/>',
    speaker: '<path d="M2 6h3l3-3v10l-3-3H2ZM10.5 5a4 4 0 0 1 0 6M13 3a7 7 0 0 1 0 10"/>'
};
const icon = name => `<svg class="icon" aria-hidden="true" viewBox="0 0 16 16" fill="none"
    stroke="currentColor" stroke-width="1.35" stroke-linecap="round" stroke-linejoin="round">${icons[name]}</svg>`;
const esc = (value = "") => String(value).replace(/[&<>"']/g, character =>
    ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" })[character]);
const lang = entry => entry.input === "automatic" ? entry.detected : entry.input;
const langAttr = entry => lang(entry) === "ja" ? ' lang="ja"' : "";
const localeDate = new Intl.DateTimeFormat("zh-CN", { month: "long", day: "numeric" });
const dateText = value => localeDate.format(new Date(value));
const dateKey = value => {
    const date = new Date(value);
    const pad = value => String(value).padStart(2, "0");
    return `${date.getFullYear()}-${pad(date.getMonth() + 1)}-${pad(date.getDate())}`;
};
const monthKey = value => dateKey(value).slice(0, 7);
const byDate = (a, b) => b.date.localeCompare(a.date);
const origins = entry => [...entry.origins].sort(byDate);
const sourceKey = origin => state.sourceInfo?.[origin.id]?.key;
const source = origin => {
    const info = state.sourceInfo?.[origin.id];
    return state.sourceNames?.[info?.key] ?? info?.name ?? origin.app ?? "未记录出处";
};
const sourceFolders = () => state.sourceFolders ?? [];
const folderContains = (folder, key) => folder?.sources.includes(key) ?? false;

let state = {
    entries: [], folders: [], preferences: { input: "automatic", output: "zh", hotkey: "opt+W" },
    working: [], hasKey: false, shortcutRegistered: true
};
let filter = { type: "all", value: "" };
let selected;
let selectedOrigin;
let presented;
let expandedOriginRecords = false;
let activeEditor;
let openSettings = false;
let videoMode = false;
let receivedState = false;
let onboardingStep = 0;
let finishingOnboarding = false;
const openMonths = new Set();
const closedSourceFolders = new Set();
let sourceDrag;
let sourceDrop;
let focusMovedSource;
const checkedWords = new Set();
let reviewing;
let visibleIds = [];
let playback;
let playbackSequence = 0;
let sidebarMenuTarget;
const sidebar = element("sidebar");
const sidebarMenu = element("sidebar-menu");
const results = element("entries");
const detail = element("detail");
const dialog = element("editor");
const preferences = element("preferences");
const onboarding = element("onboarding");
const onboardingForm = element("onboarding-form");
const onboardingKey = element("onboarding-api-key");

function button(action, title, properties = "", style = "") {
    return `<button type="button" data-action="${action}" class="outline ${style}" ${properties}>${title}</button>`;
}

function filterButton(type, value, label, extra = "", leading = "") {
    const active = filter.type === type && filter.value === value;
    return `<button type="button" class="nav-button ${extra}" data-action="filter"
        ${type === "source" ? 'aria-keyshortcuts="Alt+ArrowUp Alt+ArrowDown"' : ""}
        data-type="${type}" data-value="${esc(value)}" aria-current="${active}">
        ${leading}<span>${esc(label)}</span></button>`;
}

function organizationButton(info) {
    return `<button type="button" class="text-button row-menu" data-action="sidebarMenu"
        aria-label="更多操作" aria-expanded="false" ${info}>⋯</button>`;
}

function sourceRow(key, name) {
    const info = `data-organize="source" data-source="${esc(key)}"`;
    return `<div class="sidebar-row source-row" ${info}>
        ${filterButton("source", key, name)}${organizationButton(info)}</div>`;
}

function folderRow(folder, section) {
    const isSource = section === "sources";
    const info = `data-organize="folder" data-section="${section}" data-folder="${esc(folder.id)}"`;
    const expanded = !closedSourceFolders.has(folder.id);
    const toggle = isSource && folder.sources.length ?
        `<button type="button" class="text-button folder-toggle" data-action="toggleSourceFolder"
            data-folder="${esc(folder.id)}" aria-label="${expanded ? "收起" : "展开"}出处"
            aria-expanded="${expanded}">${expanded ? "⌄" : "›"}</button>` : "";
    return `<div class="sidebar-row" ${info} ${isSource ? `data-drop-folder="${esc(folder.id)}"` : ""}>
        ${toggle}${filterButton(isSource ? "sourceFolder" : "folder", folder.id, folder.name, "", icon("folder"))}
        ${organizationButton(info)}</div>`;
}

function sourceTree(sources) {
    const folders = sourceFolders();
    const ranks = new Map((state.sourceOrder ?? []).map((key, index) => [key, index]));
    const sorted = [...sources].sort(([a, nameA], [b, nameB]) =>
        (ranks.get(a) ?? Infinity) - (ranks.get(b) ?? Infinity) || nameA.localeCompare(nameB, "zh-CN") || a.localeCompare(b));
    const rows = folders.map(folder => `${folderRow(folder, "sources")}
        ${closedSourceFolders.has(folder.id) ? "" : `<div class="source-children">${sorted
            .filter(([key]) => folderContains(folder, key)).map(([key, name]) => sourceRow(key, name)).join("")}</div>`}`);
    rows.push(...sorted.filter(([key]) => !folders.some(folder => folderContains(folder, key)))
        .map(([key, name]) => sourceRow(key, name)));
    return rows.join("") || '<p class="meta">还没有出处</p>';
}

function availableSources() {
    const sources = new Map();
    for (const entry of state.entries) {
        for (const record of entry.origins) {
            const key = sourceKey(record);
            if (key) sources.set(key, source(record));
        }
    }
    return sources;
}

function renderSidebar() {
    if (sourceDrag?.active) return;
    const scroll = sidebar.scrollTop;
    const dates = new Map();
    for (const entry of state.entries) {
        for (const record of entry.origins) {
            const month = monthKey(record.date);
            if (!dates.has(month)) dates.set(month, new Map());
            dates.get(month).set(dateKey(record.date), dateText(record.date));
        }
    }
    const months = [...dates.keys()].sort().reverse();
    sidebar.innerHTML = `
        ${filterButton("all", "", "全部词条", "", icon("bookmark"))}
        <section><h3>按日期</h3>
        ${months.map(month => {
            const [year, number] = month.split("-");
            const expanded = openMonths.has(month);
            return `<div class="month-row">
                <button type="button" class="text-button" data-action="month" data-value="${month}"
                    aria-expanded="${expanded}" aria-label="${expanded ? "收起" : "展开"}月份">${expanded ? "⌄" : "›"}</button>
                ${filterButton("month", month, `${year} 年 ${Number(number)} 月`)}
                </div>${expanded ? [...dates.get(month)].sort(([a], [b]) => b.localeCompare(a))
                    .map(([key, name]) => filterButton("day", key, name, "month-day")).join("") : ""}`;
        }).join("") || '<p class="meta">收藏后按月份归档</p>'}
        </section>
        <section><div class="section-heading source-root" data-drop-folder="" title="将出处拖到这里，移回顶层"><h3>按出处</h3>
            ${button("newFolder", "+ 新建文件夹", 'data-section="sources"', "dashed")}</div>
            ${sourceTree(availableSources())}
        </section>
        <section><div class="section-heading"><h3>我的文件夹</h3>
            ${button("newFolder", "+ 新建文件夹", 'data-section="personal"', "dashed")}</div>
        ${state.folders.map(folder => folderRow(folder, "personal")).join("") ||
            '<p class="meta">还没有自建文件夹</p>'}</section>
        <section>${filterButton("video", "", "视频词条")}</section>`;
    sidebar.scrollTop = scroll;
}

function recordsInFilter(entry) {
    const records = origins(entry);
    switch (filter.type) {
        case "source": return records.filter(record => sourceKey(record) === filter.value);
        case "sourceFolder": {
            const folder = sourceFolders().find(folder => folder.id === filter.value);
            return records.filter(record => folderContains(folder, sourceKey(record)));
        }
        case "day": return records.filter(record => dateKey(record.date) === filter.value);
        case "month": return records.filter(record => monthKey(record.date) === filter.value);
        case "folder": return state.folders.find(folder => folder.id === filter.value)?.entries.includes(entry.id) ? records : [];
        default: return records;
    }
}

function collectionContext(entry) {
    const record = entry.origins.find(origin => origin.id === selectedOrigin) ??
        (["source", "sourceFolder"].includes(filter.type) ? recordsInFilter(entry)[0] : undefined);
    return record ? { origin: record.id } : {};
}

window.captureWordSelection = () => {
    const selection = window.getSelection();
    if (!selection?.rangeCount || selection.isCollapsed) return null;
    const range = selection.getRangeAt(0);
    const selector = ".video-dialogue, [data-capture-text]";
    const context = node => (node.nodeType === Node.ELEMENT_NODE ? node : node.parentElement)?.closest(selector);
    const from = context(range.startContainer);
    if (!from || from !== context(range.endContainer)) return null;
    const text = selection.toString();
    const video = from.closest("[data-study][data-index]");
    if (video) return { text, id: video.dataset.study, line: Number(video.dataset.index) };
    const { id, origin, part, example } = from.dataset;
    const result = { text, id, origin: origin ?? "" };
    if (part !== undefined) result.part = Number(part);
    if (example !== undefined) result.example = Number(example);
    return result;
};

function renderEntries() {
    const history = filter.type === "video";
    element("book").classList.toggle("show-video-history", history);
    element("word-results").hidden = history;
    detail.hidden = history;
    element("video-history").hidden = !history;
    element("video-history-detail").hidden = !history;
    if (history) {
        window.renderVideoHistory(state.videoHistory ?? []);
        return;
    }
    const query = element("search").value.trim().toLocaleLowerCase();
    const visible = state.entries.map(entry => ({ entry, records: recordsInFilter(entry) }))
        .filter(({ entry, records }) => records.length && (!query || [
            entry.text, entry.analysis?.meaning, entry.analysis?.usage,
            ...entry.origins.map(record => record.sentence)
        ].some(value => value?.toLocaleLowerCase().includes(query))))
        .sort((a, b) => byDate(a.records[0], b.records[0]));
    visibleIds = visible.map(({ entry }) => entry.id);
    if (!visible.some(({ entry }) => entry.id === selected)) {
        selected = visible[0]?.entry.id;
        selectedOrigin = undefined;
    }
    const title = element("list-title");
    const activeFolder = filter.type === "folder" ? state.folders.find(folder => folder.id === filter.value) :
        (filter.type === "sourceFolder" ? sourceFolders().find(folder => folder.id === filter.value) : undefined);
    title.textContent = playback ? "列表播放" : query ? "搜索结果" :
        activeFolder?.name ?? (filter.type === "source" && visible.length ? source(visible[0].records[0]) : "最近收藏");
    element("search").hidden = Boolean(playback);
    element("play-list").disabled = !playback && !visibleIds.length;
    element("play-list").textContent = playback ? (playback.paused ? "继续" : "暂停") : "播放列表";
    element("stop-list").hidden = !playback;
    if (playback) {
        const entry = state.entries.find(item => item.id === playback.ids[playback.index]);
        const showTranslation = playback.paused || state.preferences.playbackShowsTranslation;
        const translation = entry?.analysis?.meaning;
        if (results.dataset.playbackToken !== playback.token) {
            const focusedIndex = document.activeElement?.dataset.playbackIndex;
            results.innerHTML = playback.ids.map((_, index) =>
                `<button type="button" class="entry" data-playback-index="${index}">词条 ${index + 1}</button>`).join("");
            results.dataset.playbackToken = playback.token;
            if (focusedIndex !== undefined) results.children[Number(focusedIndex)]?.focus({ preventScroll: true });
        }
        for (const row of results.children) {
            row.setAttribute("aria-current", Number(row.dataset.playbackIndex) === playback.index);
        }
        detail.innerHTML = `<div class="empty">
            <div role="status"><h1>${playback.paused ? "已暂停" : "正在播放"}</h1>
                <p>第 ${playback.index + 1} 项，共 ${playback.ids.length} 项</p></div>
            ${playback.paused && entry ? `<p class="playback-original"${langAttr(entry)}><span class="marker">${esc(entry.text)}</span></p>` : ""}
            ${showTranslation && entry ? `<p class="meaning">${esc(translation || "未生成释义")}</p>` : ""}
            <p class="meta">双击词条或聚焦后按回车，从该条开始播放。按空格暂停或继续。</p></div>`;
        results.querySelector('[aria-current="true"]')?.scrollIntoView({ block: "nearest" });
        return;
    }
    delete results.dataset.playbackToken;
    results.innerHTML = visible.map(({ entry, records }) => {
        const names = new Set(records.map(sourceKey));
        const first = records[0];
        const summary = names.size > 1 ? `${source(first)} 等 ${names.size} 个出处` : source(first);
        return `<button type="button" data-action="select" data-id="${esc(entry.id)}" class="entry"
            ${filter.type === "source" ? `data-move-from="${esc(filter.value)}"` : ""}
            ${["folder", "source"].includes(filter.type) ? 'aria-haspopup="true" aria-expanded="false"' : ""} aria-current="${entry.id === selected}">
            <span class="entry-title"${langAttr(entry)}><span>${esc(entry.text)}</span></span>
            <span class="entry-gloss">${esc(entry.analysis?.meaning ?? (state.working.includes(entry.id) ? "正在查词…" : "未生成释义"))}</span>
            <span class="meta">${esc(summary)} · ${esc(dateText(first.date))}</span>
            </button>`;
    }).join("") || '<p class="meta empty">这里还没有词条。</p>';
    renderDetail(visible.find(({ entry }) => entry.id === selected)?.entry);
}

function startPlayback(ids, index = 0) {
    playback = { token: String(++playbackSequence), ids, index, paused: false };
    renderEntries();
    native("startPlayback", { token: playback.token, ids, index });
}

function stopPlayback() {
    if (!playback) return;
    native("stopPlayback", { token: playback.token });
    playback = undefined;
}

function markedText(text, term) {
    const position = text.indexOf(term);
    if (position < 0) return esc(text);
    return `${esc(text.slice(0, position))}<mark class="marker">${esc(term)}</mark>${esc(text.slice(position + term.length))}`;
}

function renderRecord(entry, record) {
    const id = `data-id="${esc(entry.id)}" data-origin="${esc(record.id)}"`;
    const attribution = record.url ?
        `<button type="button" class="source-label text-button" data-action="source" ${id}>${esc(source(record))}</button>` :
        `<span class="source-label">${esc(source(record))}</span>`;
    return `<article class="original"><header class="original-head">${attribution}
        <span class="meta">${esc(dateText(record.date))}</span>
        ${record.isAIExample ? '<span class="meta">AI 例句</span>' : ""}
        ${record.sentence ? "" : `<button type="button" class="text-button" data-action="context" ${id}>补原句</button>`}
        <details><summary class="outline dashed" aria-label="收藏记录操作">更多…</summary><div class="menu">
            <button type="button" data-action="context" ${id}>${record.sentence ? "编辑原句" : "补原句"}</button>
            <button type="button" class="destructive" data-action="removeOrigin" ${id} ${entry.origins.length === 1 ? "disabled" : ""}>删除这次收藏</button>
        </div></details></header>
        ${record.title && record.title !== source(record) && record.title !== record.app ?
            `<p class="meta window-title">${esc(record.title)}</p>` : ""}
        ${record.sentence ? `<p data-capture-text ${id}${langAttr(entry)}>${markedText(record.sentence, entry.text)}</p>` : ""}
        </article>`;
}

function renderDetail(entry) {
    const sameSelection = presented === entry?.id;
    const scroll = sameSelection ? detail.scrollTop : 0;
    if (!sameSelection) {
        expandedOriginRecords = false;
        checkedWords.clear();
    }
    presented = entry?.id;
    if (!entry) {
        detail.innerHTML = `<div class="empty"><h1>你的词本</h1><p>${state.entries.length ?
            "试着切换筛选或搜索关键词。" :
            `在网页或其他 App 里选中文字，按 <kbd class="shortcut">${esc(state.preferences.hotkey)}</kbd> 查词并收藏。`}</p>
            ${state.entries.length ? "" : button("permission", "开启辅助功能", "", "dashed")}</div>`;
        return;
    }
    const id = `data-id="${esc(entry.id)}"`;
    const working = state.working.includes(entry.id);
    const analysis = entry.analysis;
    const context = collectionContext(entry);
    const captureText = `data-capture-text ${id} data-origin="${esc(context.origin ?? "")}"`;
    const records = origins(entry);
    const preferred = records.findIndex(record => record.id === context.origin);
    if (preferred > 0) records.unshift(records.splice(preferred, 1)[0]);
    const regenerate = button("generate", working ? "正在生成…" : "生成释义", `${id} ${working ? "disabled" : ""}`, "primary");
    detail.innerHTML = `
        <header class="detail-head">
            <h1><span class="marker" ${captureText}${langAttr(entry)}>${esc(entry.text)}</span>
                <button type="button" class="text-button" aria-label="播放读音" data-action="speak" ${id}>${icon("speaker")}</button>
            </h1>
            <div class="detail-actions">
                ${button("edit", "编辑", id)}
                <details><summary class="outline dashed">更多…</summary><div class="menu">
                    <button type="button" data-action="generate" ${id} ${working ? "disabled" : ""}>重新生成释义</button>
                    <button type="button" data-action="addToFolder" ${id}>整理到文件夹</button>
                    <button type="button" class="destructive" data-action="remove" ${id}>删除词条</button>
                </div></details>
            </div>
        </header>
        <p class="detail-language meta">${dictionary[lang(entry)]} → ${entry.output === "en" ? "英文" : "中文"}</p>
        ${analysis ? `<section>
            <h2 class="underlined">${analysis.kind === "sentence" ? "整句翻译" : "释义与用法"}</h2>
            <p class="meaning">${esc(analysis.meaning)}</p>
            ${analysis.reading ? `<p class="reading" lang="ja">${esc(analysis.reading)}</p>` : ""}
            ${analysis.usage && analysis.kind !== "sentence" ? `<p class="usage">${esc(analysis.usage)}</p>` : ""}
            ${entry.needsRegeneration ? '<p class="meta">原文或原句已修改，可重新生成释义。</p>' : ""}
            ${working ? '<p class="meta">正在生成新的释义…</p>' : ""}
        </section>` : `<section class="placeholder"><h2><span class="marker">${working ? "正在生成释义…" : "还没有释义"}</span></h2>
            <p>${state.hasKey ? "已保存原文和出处。" : "已保存原文，可在设置中填写 API Key。"}</p>
            ${regenerate}</section>`}
        ${analysis?.breakdown?.length ? `<section><h2 class="underlined">AI 句子分析</h2>
            <ul class="breakdown">${analysis.breakdown.map((part, index) =>
                `<li><span><span class="marker" ${captureText} data-part="${index}"${langAttr(entry)}>${esc(part.text)}</span></span><span>${esc(part.explanation)}</span></li>`).join("")}</ul></section>` : ""}
        ${analysis?.kind === "sentence" && analysis.usage ? `<section><h2>整体用法</h2><p>${esc(analysis.usage)}</p></section>` : ""}
        ${renderWordReview(entry, working, regenerate)}
        <section><h2>收藏记录（${records.length}）</h2>
            ${(expandedOriginRecords ? records : records.slice(0, 1)).map(record => renderRecord(entry, record)).join("")}
            ${records.length > 1 ? button("origins", expandedOriginRecords ? "收起收藏记录" : "查看全部收藏记录", "", "primary") : ""}
        </section>
        ${analysis?.examples?.length ? `<section><h2>AI 例句</h2><ul class="examples">${analysis.examples.map((example, index) =>
            `<li><span ${captureText} data-example="${index}"${langAttr(entry)}>${esc(example.text)}</span><p class="meta">${esc(example.translation)}</p></li>`).join("")}</ul></section>` : ""}`;
    detail.scrollTop = scroll;
    updateReviewControls();
}

function renderWordReview(entry, working, regenerate) {
    if (entry.analysis?.kind !== "sentence" || entry.needsRegeneration) return "";
    const rows = state.reviews?.[entry.id] ?? [];
    if (!rows.length && !entry.analysis.reviewWords) return `<section class="word-review">
        <h2>选择要单独保存的生词、短语和句型</h2>
        <p class="meta">重新生成释义可提取生词、短语和句型。</p>${regenerate}</section>`;
    const pending = rows.filter(row => !row.decision);
    const keys = new Set(pending.map(row => row.key));
    for (const key of checkedWords) if (!keys.has(key)) checkedWords.delete(key);
    const disabled = reviewing === entry.id ? "disabled" : "";
    return `<section class="word-review">
        <header class="review-head">
            <h2><label><input type="checkbox" data-review-all aria-label="全选待处理的生词、短语和句型"
                ${pending.length ? disabled : "disabled"}><span class="marker">选择要单独保存的生词、短语和句型</span></label></h2>
            <div class="review-actions"><span class="meta" data-review-count aria-live="polite"></span>
                ${button("saveWords", "保存", "data-review-bulk disabled", "primary")}
                ${button("skipWords", "略过", "data-review-bulk disabled")}</div>
        </header>
        <p class="meta" data-review-feedback tabindex="-1">${working ? "正在生成新的释义…" : "已收藏的条目自动隐藏。"}</p>
        <ul class="review-list">${rows.map(row => {
            const key = esc(row.key);
            return `<li>
                ${row.decision ? "" : `<input type="checkbox" data-review-word="${key}" aria-label="选择 ${esc(row.text)}"
                    ${checkedWords.has(row.key) ? "checked" : ""} ${disabled}>`}
                <span class="review-term"${langAttr(entry)}>${esc(row.text)}</span>
                <span class="meta">${esc(row.explanation)}</span>
                <div class="review-actions">${row.decision ?
                    `<span class="review-status ${row.decision === "saved" ? "review-saved" : ""}">${row.decision === "saved" ? "✓ 已保存" : "× 已略过"}</span>` :
                    button("saveWords", "保存", `data-review-key="${key}" ${disabled}`) +
                    button("skipWords", "略过", `data-review-key="${key}" ${disabled}`)}</div>
            </li>`;
        }).join("")}</ul></section>`;
}

function updateReviewControls() {
    const all = detail.querySelector("[data-review-all]");
    if (!all) return;
    const fields = [...detail.querySelectorAll("[data-review-word]")];
    all.checked = fields.length > 0 && fields.every(field => field.checked);
    detail.querySelector("[data-review-count]").textContent = !fields.length ? "没有待处理的条目" :
        (checkedWords.size ? `已选 ${checkedWords.size} 个` : "");
    for (const button of detail.querySelectorAll("[data-review-bulk]")) {
        button.disabled = !checkedWords.size || reviewing === selected;
    }
}

function openEditor(action, entry, record, organization = {}) {
    activeEditor = { action, id: entry?.id, origin: record?.id, organization };
    const title = element("dialog-title");
    const fields = element("editor-fields");
    const submit = element("submit-dialog");
    submit.hidden = action === "addToFolder";
    submit.textContent = { folder: "创建", remove: "删除词条", removeOrigin: "删除记录", deleteFolder: "确认删除",
        videoDelete: "删除历史" }[action] || "保存";
    submit.classList.toggle("danger", ["remove", "removeOrigin", "deleteFolder", "videoDelete"].includes(action));
    element("editor-cancel").textContent = action === "addToFolder" ? "完成" : "取消";
    element("dialog-notice").hidden = true;
    if (["folder", "renameFolder", "renameSource"].includes(action)) {
        title.textContent = { folder: "新建文件夹", renameFolder: "重命名文件夹", renameSource: "重命名出处" }[action];
        const section = organization.section === "sources" ? "按出处" : "我的文件夹";
        const folder = (organization.section === "sources" ? sourceFolders() : state.folders)
            .find(folder => folder.id === organization.folder);
        const original = Object.values(state.sourceInfo ?? {}).find(info => info.key === organization.source)?.name;
        const current = action === "renameSource" ? state.sourceNames?.[organization.source] ?? original : folder?.name;
        const location = action === "folder" ? `<p class="meta">位置 · ${section}</p>` : "";
        fields.innerHTML = `${location}<label>名称<input name="name" maxlength="60" required autofocus
            placeholder="例如：阅读摘录" value="${esc(current ?? "")}"></label>`;
    } else if (action === "deleteFolder") {
        const isSource = organization.section === "sources";
        const folder = (isSource ? sourceFolders() : state.folders).find(folder => folder.id === organization.folder);
        title.textContent = `删除「${folder?.name ?? "文件夹"}」？`;
        const keep = isSource ? "文件夹里的出处移回「按出处」顶层。" : "词条仍保留在词本及其他文件夹。";
        const remove = isSource ? "删除这些出处的收藏记录。还有其他出处的单词会保留。" :
            "删除这些词条，它们也会从其他个人文件夹移除。";
        fields.innerHTML = `<label><span><input type="radio" name="disposition" value="keep" required> 保留单词</span>
            <small class="meta">${keep}</small></label>
            <label><span><input type="radio" name="disposition" value="delete" required> 一并删除</span>
            <small class="meta">${remove}</small></label>`;
    } else if (action === "videoRename") {
        title.textContent = "重命名视频";
        fields.innerHTML = '<label>标题<input name="name" maxlength="160" autofocus></label>' +
            '<p class="meta">留空可恢复默认标题。</p>';
        const name = fields.querySelector("input");
        name.value = entry.title;
    } else if (action === "videoDelete") {
        title.textContent = `删除「${entry.title}」的提取历史？`;
        fields.textContent = "再次提取时会重新读取视频。已收藏的句子仍保留在词本中。";
    } else if (action === "addSourceEntries") {
        title.textContent = "添加到文件夹";
        const count = state.entries.filter(entry => entry.origins.some(record => sourceKey(record) === organization.source)).length;
        fields.innerHTML = `<p class="meta">将该出处的 ${count} 条词条加入所选文件夹，原出处会保留。</p>
            <label>我的文件夹<select name="folder" required autofocus>
                ${state.folders.map(folder => `<option value="${esc(folder.id)}">${esc(folder.name)}</option>`).join("")}
            </select></label>`;
    } else if (action === "moveSource") {
        title.textContent = "添加到出处文件夹";
        const current = sourceFolders().find(folder => folderContains(folder, organization.source));
        fields.innerHTML = `<label>出处文件夹<select name="folder" autofocus>
            <option value="">留在「按出处」顶层</option>
            ${sourceFolders().map(folder => `<option value="${esc(folder.id)}"
                ${folder.id === current?.id ? "selected" : ""}>${esc(folder.name)}</option>`).join("")}
            </select></label>`;
    } else if (action === "moveEntrySource") {
        title.textContent = "移动到其他出处";
        const targets = [...availableSources()].filter(([key]) => key !== organization.source);
        fields.innerHTML = `<label>目标出处<select name="target" required autofocus>
            <option value="">请选择出处</option>
            ${targets.map(([key, name]) => `<option value="${esc(key)}">${esc(name)}</option>`).join("")}
            </select></label>`;
    } else if (action === "edit") {
        const options = values => values.map(value =>
            `<option value="${value}">${dictionary[value]}</option>`).join("");
        title.textContent = "编辑词条";
        fields.innerHTML = `<label>原文<textarea name="text" required autofocus>${esc(entry.text)}</textarea></label>
            <div class="language-fields"><label>输入语言<select name="input">${options(["automatic", "en", "ja", "zh"])}</select></label>
            <label>输出语言<select name="output">${options(["zh", "en"])}</select></label></div>
            <p class="meta">原文或语言修改后，可手动重新生成释义。</p>`;
        fields.querySelector('[name="input"]').value = entry.input;
        fields.querySelector('[name="output"]').value = entry.output;
    } else if (action === "context") {
        title.textContent = record.sentence ? "编辑原句" : "补原句";
        fields.innerHTML = `<label>原句<textarea name="sentence" autofocus>${esc(record.sentence ?? "")}</textarea></label>`;
    } else if (action === "addToFolder") {
        title.textContent = "整理到文件夹";
        fields.innerHTML = state.folders.map(folder =>
            `<label><span><input type="checkbox" data-membership data-id="${esc(entry.id)}" data-folder="${esc(folder.id)}"
                ${folder.entries.includes(entry.id) ? "checked" : ""}> ${esc(folder.name)}</span></label>`).join("") ||
            '<p>在左侧新建文件夹后，就能把词条整理进去。</p>';
    } else {
        title.textContent = action === "remove" ? "删除词条？" : "删除这次收藏？";
        fields.textContent = action === "remove" ? "释义及该词条的所有收藏记录也会删除。" :
            "这个出处和原句会被删除，词条与其他收藏记录会保留。";
    }
    dialog.showModal();
}

function closeSidebarMenu(restoreFocus = false) {
    sidebarMenu.hidden = true;
    const anchor = sidebarMenuTarget?.matches(".entry") ? sidebarMenuTarget : sidebarMenuTarget?.querySelector(".row-menu");
    anchor?.setAttribute("aria-expanded", "false");
    if (restoreFocus) anchor?.focus();
    sidebarMenuTarget = undefined;
}

function showSidebarMenu(row, x, y) {
    const { organize, source: key, section, folder } = row.dataset;
    closeSidebarMenu();
    sidebarMenuTarget = row;
    const actionButton = (action, name, disabled = false) => `<button type="button" data-action="${action}"
        data-source="${esc(key ?? "")}" data-section="${esc(section ?? "")}" data-folder="${esc(folder ?? "")}"
        ${disabled ? "disabled" : ""}>${name}</button>`;
    sidebarMenu.innerHTML = organize === "source" ?
        actionButton("renameSource", "重命名出处") +
            actionButton("addSourceEntries", "添加到文件夹…", !state.folders.length) +
            actionButton("moveSource", "添加到出处文件夹…", !sourceFolders().length) :
        actionButton("renameFolder", "重命名文件夹") + actionButton("deleteFolder", "删除文件夹…");
    row.querySelector(".row-menu")?.setAttribute("aria-expanded", "true");
    openContextMenu(x, y);
}

function openContextMenu(x, y) {
    sidebarMenu.hidden = false;
    sidebarMenu.style.left = `${Math.max(0, Math.min(x, window.innerWidth - sidebarMenu.offsetWidth - 4))}px`;
    sidebarMenu.style.top = `${Math.max(0, Math.min(y, window.innerHeight - sidebarMenu.offsetHeight - 4))}px`;
    sidebarMenu.querySelector("button")?.focus();
}

function clearDropTarget() {
    sourceDrop?.row.classList.remove(sourceDrop.style);
    sourceDrop = undefined;
}

function setSettings(visible) {
    if (visible && playback) {
        stopPlayback();
        renderEntries();
    }
    openSettings = visible;
    onboarding.hidden = true;
    element("settings-button").hidden = false;
    element("app-mode").hidden = visible;
    element("book").hidden = visible || videoMode;
    element("video").hidden = visible || !videoMode;
    element("settings").hidden = !visible;
    element("settings-button").textContent = visible ? (videoMode ? "返回视频模式" : "返回词本") : "设置";
    element("mode-book").setAttribute("aria-current", videoMode ? "false" : "page");
    element("mode-video").setAttribute("aria-current", videoMode ? "page" : "false");
    preferences.elements.key.value = "";
    if (visible) {
        preferences.elements.input.value = state.preferences.input;
        preferences.elements.output.value = state.preferences.output;
        preferences.elements.hotkey.value = state.preferences.hotkey;
        preferences.elements.playbackInterval.value = state.preferences.playbackInterval ?? 1;
        preferences.elements.playbackShowsTranslation.checked = state.preferences.playbackShowsTranslation ?? false;
        preferences.elements.pauseVideoForSubtitle.checked = state.preferences.pauseVideoForSubtitle ?? true;
        preferences.elements.subtitleShowsTranslationPopup.checked = state.preferences.subtitleShowsTranslationPopup ?? true;
        preferences.elements.clearKey.checked = false;
        element("api-key").placeholder = state.hasKey ? "************" : "";
        element("key-state").textContent = state.keyRemovalPending ? "已停用 · 钥匙串条目待清除。" :
            state.hasKey ? "已配置 · 留空则保留。" :
            (state.keyUnknown ? "首次查词时检查钥匙串 · 留空则保留原设置。" : "尚未配置 · 仍可收藏原文。");
        element("clear-label").textContent = state.keyRemovalPending ? "重试删除钥匙串中的 Key" : "清除已配置的 Key";
        element("clear-option").hidden = !state.hasKey && !state.keyUnknown && !state.keyRemovalPending;
    }
}

function updateOnboardingPermissions({ accessibility, screenRecording }) {
    state.accessibility = accessibility;
    state.screenRecording = screenRecording;
    element("onboarding-permission-status").textContent = accessibility ?
        "权限状态 · 已开启，可以继续。" : "权限状态 · 未开启。返回 CaptureWord 后会检查权限。";
    element("onboarding-screen-status").textContent = screenRecording ?
        "权限状态 · 已开启。" : "权限状态 · 未开启，可以稍后设置。";
    const next = element("onboarding-next-permission");
    next.disabled = !accessibility;
    next.classList.toggle("primary", accessibility);
    if (!accessibility && onboardingStep !== 0) showOnboardingStep(0);
}

function showOnboardingStep(step) {
    onboardingStep = step;
    for (const node of onboarding.querySelectorAll("[data-step-panel]")) {
        node.hidden = Number(node.dataset.stepPanel) !== step;
        if (!node.hidden) node.querySelector("h1").focus({ preventScroll: true });
    }
    for (const label of onboarding.querySelectorAll("[data-step-label]")) {
        const index = Number(label.dataset.stepLabel);
        label.classList.toggle("complete", index < step);
        label.setAttribute("aria-current", index === step ? "step" : "false");
        label.firstElementChild.textContent = index < step ? "✓" : String(index + 1);
    }
}

function showOnboarding() {
    stopPlayback();
    openSettings = false;
    videoMode = false;
    element("app-mode").hidden = true;
    element("book").hidden = true;
    element("video").hidden = true;
    element("settings").hidden = true;
    element("settings-button").hidden = !state.replayingOnboarding;
    element("settings-button").textContent = "返回词本";
    onboarding.hidden = false;
    onboardingForm.elements.input.value = state.preferences.input;
    onboardingForm.elements.output.value = state.preferences.output;
    onboardingKey.value = "";
    onboardingKey.type = "password";
    element("onboarding-reveal").textContent = "显示";
    element("onboarding-key-status").textContent = state.hasKey ?
        "已配置 API Key。留空可保留原来的 Key。" : "API Key 保存在这台 Mac 的钥匙串。";
    updateOnboardingPermissions(state);
    updateOnboardingButtons();
    showOnboardingStep(0);
}

function updateOnboardingButtons() {
    element("onboarding-save").disabled = finishingOnboarding || (!onboardingKey.value.trim() && !state.hasKey);
    element("onboarding-skip").disabled = finishingOnboarding;
}

function finishOnboarding(skipKey) {
    if (onboardingStep !== 2 || finishingOnboarding || !state.accessibility) return;
    const key = skipKey ? "" : onboardingKey.value.trim();
    if (!skipKey && !key && !state.hasKey) return;
    finishingOnboarding = true;
    updateOnboardingButtons();
    notice("");
    native("finishOnboarding", {
        input: onboardingForm.elements.input.value,
        output: onboardingForm.elements.output.value,
        key, skipKey
    });
}

function notice(message) {
    const target = dialog.open ? element("dialog-notice") : element("notice");
    target.textContent = message;
    target.hidden = !message;
}

window.captureWordReceive = (event, payload) => {
    if (event === "state") {
        const previous = state;
        state = payload;
        if ((filter.type === "folder" && !state.folders.some(folder => folder.id === filter.value)) ||
            (filter.type === "sourceFolder" && !sourceFolders().some(folder => folder.id === filter.value))) {
            filter = { type: "all", value: "" };
        }
        if (!previous.entries.length && state.entries.length) {
            const latest = state.entries.flatMap(entry => entry.origins).sort(byDate)[0];
            if (latest) openMonths.add(monthKey(latest.date));
        }
        if (state.storageUnavailable) notice("词本无法读取。原文件已保留。");
        else if (!state.shortcutRegistered) notice("快捷键未注册，请在设置中更换。");
        element("subtitle-shortcut-status").hidden = state.subtitleShortcutRegistered !== false;
        if (state.needsOnboarding && (!receivedState || !previous.needsOnboarding)) {
            showOnboarding();
        } else if (state.needsOnboarding) {
            updateOnboardingPermissions(state);
        } else if (!receivedState || previous.needsOnboarding) {
            onboardingKey.value = "";
            setSettings(false);
        }
        receivedState = true;
        closeSidebarMenu();
        renderSidebar();
        if (focusMovedSource) {
            [...sidebar.querySelectorAll(".source-row")].find(row => row.dataset.source === focusMovedSource)
                ?.querySelector(".nav-button")?.focus({ preventScroll: true });
            focusMovedSource = undefined;
        }
        renderEntries();
        window.syncVideoRows(state.entries);
    } else if (event === "playback" && playback?.token === payload.token) {
        const stoppedWithFocus = payload.ended && (document.activeElement === element("stop-list") ||
            results.contains(document.activeElement));
        playback = payload.ended ? undefined : { ...playback, ...payload };
        renderEntries();
        if (stoppedWithFocus) element("play-list").focus();
    } else if (event === "playback") {
        window.updateVideoPlayback(payload);
    } else if (event === "permissions" && state.needsOnboarding) {
        updateOnboardingPermissions(payload);
    } else if (event === "pastedKey") {
        const visibleField = state.needsOnboarding && onboardingStep === 2 ? "onboarding-api-key" :
            (openSettings ? "api-key" : "");
        if (payload.field === visibleField) {
            const field = element(visibleField);
            field.value = payload.value;
            field.focus();
            updateOnboardingButtons();
        }
    } else if (event === "notice") {
        focusMovedSource = undefined;
        notice(payload);
        if (reviewing) {
            reviewing = undefined;
            renderDetail(state.entries.find(entry => entry.id === selected));
        }
        if (finishingOnboarding) {
            finishingOnboarding = false;
            updateOnboardingButtons();
        }
        if (dialog.open) {
            element("submit-dialog").disabled = false;
            if (activeEditor?.action === "addToFolder") {
                for (const checkbox of dialog.querySelectorAll("[data-membership]")) {
                    const folder = state.folders.find(folder => folder.id === checkbox.dataset.folder);
                    checkbox.checked = Boolean(folder?.entries.includes(checkbox.dataset.id));
                    checkbox.disabled = false;
                }
            }
        }
    } else if (event === "select") {
        stopPlayback();
        videoMode = false;
        setSettings(false);
        filter = { type: "all", value: "" };
        element("search").value = "";
        selected = payload.id;
        selectedOrigin = payload.origin || undefined;
        renderSidebar();
        renderEntries();
    } else if (event === "settings") {
        setSettings(true);
    } else if (event.startsWith("video")) {
        window.receiveVideo(event, payload);
    } else if (event === "saved") {
        if (payload === "reviewWords") {
            const restore = reviewing === selected;
            reviewing = undefined;
            notice("");
            renderDetail(state.entries.find(entry => entry.id === selected));
            if (restore) detail.querySelector("[data-review-word], [data-review-feedback]")?.focus({ preventScroll: true });
        }
        else if (payload === "settings" || payload === "settingsKeyRemovalPending") {
            setSettings(false);
            notice(payload === "settingsKeyRemovalPending" ?
                "设置已保存，API Key 已停用。钥匙串条目尚待清除，可在设置中重试。" : "");
        }
        else if (payload === "onboarding") { finishingOnboarding = false; notice(""); }
        else if (activeEditor?.action === payload && dialog.open) dialog.close();
        if (payload === "membership") {
            for (const checkbox of dialog.querySelectorAll("[data-membership]")) checkbox.disabled = false;
        }
    }
};

document.addEventListener("click", event => {
    const target = event.target.closest("[data-action]");
    if (!sidebarMenu.hidden && target?.dataset.action !== "sidebarMenu") closeSidebarMenu();
    if (!target || target.disabled) return;
    const { action, value, type, id, origin, section, folder, source: key } = target.dataset;
    const entry = state.entries.find(entry => entry.id === id);
    if (action === "filter") {
        stopPlayback();
        selectedOrigin = undefined;
        filter = { type, value };
        if (type === "month") openMonths.add(value);
        renderSidebar();
        renderEntries();
    } else if (action === "month") {
        if (openMonths.has(value)) openMonths.delete(value);
        else openMonths.add(value);
        renderSidebar();
    } else if (action === "select") {
        if (selected !== id) selectedOrigin = undefined;
        selected = id;
        renderEntries();
        results.querySelector('[aria-current="true"]')?.focus({ preventScroll: true });
    } else if (action === "origins") {
        expandedOriginRecords = !expandedOriginRecords;
        renderDetail(state.entries.find(entry => entry.id === selected));
        detail.querySelector('[data-action="origins"]')?.focus({ preventScroll: true });
    } else if (action === "toggleSourceFolder") {
        if (closedSourceFolders.has(folder)) closedSourceFolders.delete(folder);
        else closedSourceFolders.add(folder);
        renderSidebar();
    } else if (action === "sidebarMenu") {
        const row = target.closest(".sidebar-row");
        if (row === sidebarMenuTarget) { closeSidebarMenu(); return; }
        const anchor = target.getBoundingClientRect();
        showSidebarMenu(row, anchor.right, anchor.bottom);
    } else if (action === "renameVideoHistory" || action === "deleteVideoHistory") {
        const video = state.videoHistory?.find(record => record.id === id);
        if (video) openEditor(action === "renameVideoHistory" ? "videoRename" : "videoDelete", video);
    } else if (action === "newFolder") {
        openEditor("folder", undefined, undefined, { section });
    } else if (["renameFolder", "renameSource", "moveSource", "deleteFolder", "addSourceEntries"].includes(action)) {
        openEditor(action, undefined, undefined, { section, folder, source: key });
    } else if (action === "moveEntrySource" && entry) {
        openEditor(action, entry, undefined, { source: key });
    } else if (action === "removeMembership" && entry) {
        native("membership", { id, folder, enabled: false });
    } else if (action === "playList") {
        if (playback) native("togglePlayback", { token: playback.token });
        else if (visibleIds.length) {
            startPlayback(visibleIds);
            element("play-list").focus();
        }
    } else if (action === "stopList") {
        stopPlayback();
        renderEntries();
        element("play-list").focus();
    } else if (["edit", "context", "remove", "removeOrigin", "addToFolder"].includes(action) && entry) {
        target.closest("details")?.removeAttribute("open");
        openEditor(action, entry, entry.origins.find(record => record.id === origin));
    } else if (action === "pasteKey") {
        native("pasteKey", { field: target.dataset.field });
    } else if (action === "saveWords" || action === "skipWords") {
        const keys = target.hasAttribute("data-review-bulk") ? [...checkedWords] : [target.dataset.reviewKey];
        if (!selected || reviewing || !keys.length) return;
        reviewing = selected;
        for (const field of detail.querySelectorAll(".word-review input, .word-review button")) field.disabled = true;
        const sentence = state.entries.find(item => item.id === selected);
        native("reviewWords", { id: selected, keys, ...collectionContext(sentence),
            decision: action === "saveWords" ? "saved" : "skipped" });
    } else if (["permission", "generate", "source", "speak"].includes(action)) {
        target.closest("details")?.removeAttribute("open");
        native(action, { id: id ?? "", origin: origin ?? "" });
    }
});

function playFromRow(event) {
    const row = event.target.closest("[data-playback-index]");
    if (playback && row) startPlayback(playback.ids, Number(row.dataset.playbackIndex));
}

results.addEventListener("dblclick", playFromRow);
results.addEventListener("click", event => {
    if (event.detail === 0) playFromRow(event);
});

sidebar.addEventListener("contextmenu", event => {
    const row = event.target.closest(".sidebar-row");
    if (!row) return;
    event.preventDefault();
    showSidebarMenu(row, event.clientX, event.clientY);
});
sidebar.addEventListener("scroll", () => closeSidebarMenu());
function showEntryMenu(row, x, y) {
    closeSidebarMenu();
    sidebarMenuTarget = row;
    row.setAttribute("aria-expanded", "true");
    sidebarMenu.innerHTML = filter.type === "source"
        ? `<button type="button" data-action="moveEntrySource" data-id="${esc(row.dataset.id)}"
            data-source="${esc(filter.value)}" ${availableSources().size < 2 ? "disabled" : ""}>移动到其他出处…</button>`
        : `<button type="button" data-action="removeMembership"
            data-id="${esc(row.dataset.id)}" data-folder="${esc(filter.value)}">从此文件夹移除</button>`;
    openContextMenu(x, y);
}
results.addEventListener("contextmenu", event => {
    const row = event.target.closest('button[data-action="select"]');
    if (!["folder", "source"].includes(filter.type) || !row) return;
    event.preventDefault();
    showEntryMenu(row, event.clientX, event.clientY);
});
results.parentElement.addEventListener("scroll", () => closeSidebarMenu());
document.addEventListener("keydown", event => {
    if (event.key === "Escape" && !sidebarMenu.hidden) {
        closeSidebarMenu(true);
        return;
    }
    const row = event.target.closest?.('button[data-action="select"]');
    if (["folder", "source"].includes(filter.type) && row && (event.key === "ContextMenu" || (event.shiftKey && event.key === "F10"))) {
        event.preventDefault();
        const anchor = row.getBoundingClientRect();
        showEntryMenu(row, anchor.left, anchor.bottom);
        return;
    }
    if (!playback || dialog.open || event.target.closest?.("input, textarea, select, [contenteditable]") ||
        event.metaKey || event.ctrlKey || event.altKey || event.shiftKey) return;
    if (event.code === "Space") {
        event.preventDefault();
        if (!event.repeat) native("togglePlayback", { token: playback.token });
    } else if (event.key === "Escape") {
        stopPlayback();
        renderEntries();
        element("play-list").focus();
    }
});
// Use pointer capture for this in-window move. It needs no WebKit drag payload or pasteboard.
sidebar.addEventListener("pointerdown", event => {
    const row = event.target.closest(".source-row");
    if (event.button !== 0 || !row || event.target.closest(".row-menu")) return;
    sourceDrag = { id: event.pointerId, row, x: event.clientX, y: event.clientY };
});
function highlightSourceDrop(x, y) {
    const drag = sourceDrag;
    const row = document.elementFromPoint(x, y)?.closest(".source-row, [data-drop-folder]");
    let drop;
    const target = row?.dataset.source;
    if (row && target && target !== (drag.from ?? drag.row.dataset.source)) {
        if (drag.from) {
            drop = { row, style: "drop-target", command: "moveEntrySource",
                data: { id: drag.row.dataset.id, source: drag.from, target } };
        } else {
            const bounds = row.getBoundingClientRect();
            const after = y >= bounds.top + bounds.height / 2;
            drop = { row, style: after ? "drop-after" : "drop-before", command: "placeSource",
                data: { source: drag.row.dataset.source, target, after } };
        }
    } else if (row && !drag.from && row.dataset.dropFolder !== undefined) {
        drop = { row, style: "drop-target", command: "moveSource",
            data: { folder: row.dataset.dropFolder, source: drag.row.dataset.source } };
    }
    if (drop?.row === sourceDrop?.row && drop?.style === sourceDrop?.style) return;
    clearDropTarget();
    sourceDrop = drop;
    sourceDrop?.row.classList.add(sourceDrop.style);
}
results.addEventListener("pointerdown", event => {
    const row = event.target.closest("[data-move-from]");
    if (event.button !== 0 || !row) return;
    sourceDrag = { id: event.pointerId, row, from: row.dataset.moveFrom, x: event.clientX, y: event.clientY };
});
function scrollSourceDrag(drag) {
    if (sourceDrag !== drag) return;
    const bounds = sidebar.getBoundingClientRect();
    if (drag.x >= bounds.left && drag.x <= bounds.right && drag.y >= bounds.top && drag.y <= bounds.bottom) {
        const speed = drag.y < bounds.top + 28 ? -8 : (drag.y > bounds.bottom - 28 ? 8 : 0);
        if (speed) {
            sidebar.scrollTop += speed;
            highlightSourceDrop(drag.x, drag.y);
        }
    }
    requestAnimationFrame(() => scrollSourceDrag(drag));
}
document.addEventListener("pointermove", event => {
    const drag = sourceDrag;
    if (!drag || drag.id !== event.pointerId) return;
    if (!drag.active) {
        if (!(event.buttons & 1)) { sourceDrag = undefined; return; }
        if (Math.hypot(event.clientX - drag.x, event.clientY - drag.y) < 5) return;
        sidebar.setPointerCapture(event.pointerId);
        drag.active = true;
        sidebar.classList.add(drag.from ? "moving-entry" : "moving-source");
        drag.row.classList.add("moving-row");
        closeSidebarMenu();
        requestAnimationFrame(() => scrollSourceDrag(drag));
    }
    drag.x = event.clientX;
    drag.y = event.clientY;
    highlightSourceDrop(drag.x, drag.y);
});
function finishSourceDrag(event) {
    const drag = sourceDrag;
    if (!drag || drag.id !== event.pointerId) return;
    if (drag.active && event.type === "pointerup") highlightSourceDrop(event.clientX, event.clientY);
    const drop = event.type === "pointerup" ? sourceDrop : undefined;
    sourceDrag = undefined;
    if (!drag.active) return;
    clearDropTarget();
    sidebar.classList.remove("moving-source", "moving-entry");
    drag.row.classList.remove("moving-row");
    if (sidebar.hasPointerCapture(drag.id)) sidebar.releasePointerCapture(drag.id);
    if (drop?.data.folder) closedSourceFolders.delete(drop.data.folder);
    renderSidebar();
    if (drop) native(drop.command, drop.data);
}
document.addEventListener("pointerup", finishSourceDrag);
document.addEventListener("pointercancel", finishSourceDrag);
sidebar.addEventListener("lostpointercapture", finishSourceDrag);
sidebar.addEventListener("keydown", event => {
    const row = event.target.closest(".source-row");
    if (!row || !event.altKey || !["ArrowUp", "ArrowDown"].includes(event.key)) return;
    const after = event.key === "ArrowDown";
    const target = after ? row.nextElementSibling : row.previousElementSibling;
    if (!target?.matches(".source-row")) return;
    event.preventDefault();
    focusMovedSource = row.dataset.source;
    native("placeSource", { source: row.dataset.source, target: target.dataset.source, after });
});

document.addEventListener("change", event => {
    const field = event.target;
    if (field.matches("[data-membership]")) {
        field.disabled = true;
        native("membership", { id: field.dataset.id, folder: field.dataset.folder, enabled: field.checked });
    } else if (field.matches("[data-review-all], [data-review-word]")) {
        const fields = field.matches("[data-review-all]") ? detail.querySelectorAll("[data-review-word]") : [field];
        for (const item of fields) {
            item.checked = field.checked;
            if (item.checked) checkedWords.add(item.dataset.reviewWord);
            else checkedWords.delete(item.dataset.reviewWord);
        }
        updateReviewControls();
    }
});
element("settings-button").addEventListener("click", () => {
    if (state.replayingOnboarding) native("cancelOnboarding");
    else if (!state.needsOnboarding) setSettings(!openSettings);
});
element("settings-cancel").addEventListener("click", () => setSettings(false));
element("mode-book").addEventListener("click", () => {
    videoMode = false;
    setSettings(false);
});
element("mode-video").addEventListener("click", () => {
    stopPlayback();
    renderEntries();
    closeSidebarMenu();
    videoMode = true;
    setSettings(false);
    element("video-url").focus();
});
element("search").addEventListener("input", renderEntries);
element("editor-cancel").addEventListener("click", () => dialog.close());
dialog.addEventListener("close", () => { activeEditor = undefined; element("submit-dialog").disabled = false; });
element("editor-form").addEventListener("submit", event => {
    event.preventDefault();
    if (!activeEditor || activeEditor.action === "addToFolder") return;
    const data = Object.fromEntries(new FormData(event.currentTarget));
    element("submit-dialog").disabled = true;
    if (activeEditor.action === "moveSource" && data.folder) closedSourceFolders.delete(data.folder);
    native(activeEditor.action, { ...activeEditor.organization, ...data, id: activeEditor.id ?? "", origin: activeEditor.origin ?? "" });
});
preferences.addEventListener("submit", event => {
    event.preventDefault();
    const data = Object.fromEntries(new FormData(preferences));
    native("settings", { ...data, clearKey: preferences.elements.clearKey.checked,
        playbackShowsTranslation: preferences.elements.playbackShowsTranslation.checked,
        pauseVideoForSubtitle: preferences.elements.pauseVideoForSubtitle.checked,
        subtitleShowsTranslationPopup: preferences.elements.subtitleShowsTranslationPopup.checked });
});
for (const field of [element("api-key"), onboardingKey]) {
    field.addEventListener("keydown", event => {
        if (event.metaKey && !event.altKey && !event.ctrlKey && event.key.toLowerCase() === "v") {
            event.preventDefault();
            native("pasteKey", { field: field.id });
        }
    });
}
element("onboarding-open-permission").addEventListener("click", () => native("onboardingPermission"));
element("onboarding-open-screen").addEventListener("click", () => native("onboardingScreenRecording"));
element("onboarding-next-permission").addEventListener("click", () => {
    if (state.accessibility) { notice(""); showOnboardingStep(1); }
});
element("onboarding-back-permission").addEventListener("click", () => {
    showOnboardingStep(0);
    native("onboardingCheck");
});
element("onboarding-next-language").addEventListener("click", () => showOnboardingStep(2));
element("onboarding-back-language").addEventListener("click", () => showOnboardingStep(1));
element("onboarding-reveal").addEventListener("click", event => {
    const reveal = onboardingKey.type === "password";
    onboardingKey.type = reveal ? "text" : "password";
    event.currentTarget.textContent = reveal ? "隐藏" : "显示";
});
onboardingKey.addEventListener("input", updateOnboardingButtons);
element("onboarding-skip").addEventListener("click", () => finishOnboarding(true));
onboardingForm.addEventListener("submit", event => {
    event.preventDefault();
    finishOnboarding(false);
});
window.addEventListener("focus", () => {
    if (state.needsOnboarding) native("onboardingCheck");
});
renderSidebar();
renderEntries();
native("ready");
