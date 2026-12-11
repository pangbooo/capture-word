(() => {
    const byID = id => document.getElementById(id);
    const importForm = byID("video-import");
    const episodeForm = byID("video-episode-form");
    const url = byID("video-url");
    const series = byID("video-series");
    const episode = byID("video-episode");
    const language = byID("video-input");
    const status = byID("video-status");
    const apply = byID("video-apply");
    const historyList = byID("video-history-list");
    const panes = {
        import: {
            list: byID("video-lines"), title: byID("video-title"), count: byID("video-count"),
            controls: byID("video-playback"), play: byID("video-play"), stop: byID("video-stop")
        },
        history: {
            list: byID("video-history-lines"), title: byID("video-history-title"), count: byID("video-history-count"),
            controls: byID("video-history-playback"), play: byID("video-history-play"), stop: byID("video-history-stop")
        }
    };
    let importedURL;
    let retainedMetadata = false;
    let selectedHistory;
    let historySignature;
    let busy = false;
    let videoPlayback;
    let playbackSequence = 0;

    function notice(message, error = false) {
        status.textContent = message;
        status.hidden = !message;
        status.dataset.error = error;
    }

    function request() {
        return { url: url.value, input: language.value, series: series.value, episode: episode.value };
    }

    function updateActions() {
        const pane = panes.import;
        const disabled = busy || !pane.id || url.value.trim() !== importedURL;
        apply.disabled = disabled;
        for (const row of pane.list.children) {
            row.querySelectorAll("button").forEach(button => {
                button.disabled = disabled || row.dataset.pending === "true";
            });
        }
        pane.play.disabled = disabled;
    }

    function renderPlaybackControls(pane) {
        const active = videoPlayback && videoPlayback.id === pane.id;
        pane.controls.hidden = !pane.id || !pane.list.children.length;
        const focusPlay = !active && document.activeElement === pane.stop;
        pane.stop.hidden = !active;
        pane.play.textContent = active ? (videoPlayback.paused ? "继续播放" : "暂停") : "播放剧集";
        if (focusPlay) pane.play.focus({ preventScroll: true });
        const current = pane.list.querySelector('[aria-current="true"]');
        const next = active ? pane.list.children[videoPlayback.index] : undefined;
        if (current !== next) {
            current?.removeAttribute("aria-current");
            next?.setAttribute("aria-current", "true");
        }
    }

    window.updateVideoPlayback = payload => {
        if (videoPlayback?.token !== payload.token) return;
        videoPlayback = payload.ended ? undefined : { ...videoPlayback, ...payload };
        for (const pane of Object.values(panes)) renderPlaybackControls(pane);
    };

    function setBusy(message) {
        busy = Boolean(message);
        byID("video-start").disabled = busy;
        byID("video-cancel").hidden = !busy;
        url.readOnly = busy;
        series.readOnly = busy;
        episode.readOnly = busy;
        language.disabled = busy;
        updateActions();
        if (message) notice(message);
    }

    function timecode(seconds) {
        const time = Math.max(0, Math.floor(seconds));
        const part = value => String(value).padStart(2, "0");
        const hours = Math.floor(time / 3600);
        return (hours ? hours + ":" : "") + part(Math.floor(time / 60) % 60) + ":" + part(time % 60);
    }

    function button(label, action, buttonClass) {
        const element = document.createElement("button");
        element.type = "button";
        element.className = buttonClass;
        element.dataset.videoAction = action;
        element.textContent = label;
        return element;
    }

    function updateCount(pane) {
        pane.count.textContent = pane.source + " · 共 " + pane.list.children.length + " 句 · 已保存 " +
            pane.list.querySelectorAll('[data-decision="saved"]').length + " 句";
    }

    function showHistoryOrigin(data) {
        const label = data.title === data.displayTitle ? "" : data.title;
        const website = byID("video-history-website");
        byID("video-history-origin").textContent = label && data.website ? label + " · " : label;
        website.textContent = data.website;
        website.hidden = !data.website;
    }

    function setHistoryTitle(pane, title) {
        pane.title.textContent = title;
        showHistoryOrigin({ title: pane.pageTitle, displayTitle: title, website: pane.website });
    }

    function rowActions(row, entry, ignored) {
        const controls = row.querySelector(".video-actions");
        if (entry) {
            row.dataset.decision = "saved";
            const link = button("已保存", "open", "text-button");
            link.dataset.entry = entry;
            link.setAttribute("aria-label", "已保存，在词本查看");
            controls.replaceChildren(link);
        } else if (ignored) {
            row.dataset.decision = "ignored";
            const label = document.createElement("span");
            label.className = "meta";
            label.textContent = "已忽略";
            controls.replaceChildren(label);
        } else {
            controls.replaceChildren(button("保存", "save", "outline"), button("忽略", "ignore", "text-button"));
        }
    }

    function drawTranscript(data) {
        const pane = panes[data.view];
        if (!pane || (data.view === "history" && data.id !== selectedHistory)) return;
        if (pane.id && videoPlayback?.id === pane.id && data.id !== pane.id) {
            native("stopPlayback", { token: videoPlayback.token });
        }
        pane.id = data.id;
        pane.source = data.source;
        pane.title.textContent = data.title;
        pane.title.hidden = !data.title;
        if (data.view === "import") {
            importedURL = url.value.trim();
            retainedMetadata = true;
            series.value = data.series || "";
            episode.value = data.episode || "";
            notice(data.cached ? "已打开之前的提取结果。" : "");
        } else {
            pane.pageTitle = data.title;
            pane.website = data.website;
            byID("video-history-heading").hidden = false;
            byID("video-history-columns").hidden = false;
            setHistoryTitle(pane, data.displayTitle);
        }

        const ignored = new Set(data.ignored);
        const fragment = document.createDocumentFragment();
        data.lines.forEach((sentence, index) => {
            const row = document.createElement("li");
            row.dataset.index = index;
            row.dataset.study = data.id;
            row.className = "video-line";
            row.tabIndex = 0;
            row.setAttribute("aria-keyshortcuts", "Enter");
            if (index && (sentence.speaker ?? "") !== (data.lines[index - 1].speaker ?? "")) {
                row.classList.add("speaker-change");
            }
            for (const [style, value] of [["video-time", timecode(sentence.seconds)],
                                        ["video-speaker", sentence.speaker ?? ""],
                                        ["video-dialogue", sentence.text]]) {
                const cell = document.createElement("span");
                cell.className = style;
                cell.textContent = value;
                row.append(cell);
            }
            const controls = document.createElement("div");
            controls.className = "video-actions";
            row.append(controls);
            rowActions(row, data.saved[index], ignored.has(index));
            fragment.append(row);
        });
        pane.list.replaceChildren(fragment);
        updateCount(pane);
        renderPlaybackControls(pane);
        if (data.view === "import") updateActions();
        else byID("video-history-detail").scrollTop = 0;
    }

    function selectHistory(id) {
        if (id === selectedHistory) return;
        if (videoPlayback && videoPlayback.id === selectedHistory) native("stopPlayback", { token: videoPlayback.token });
        selectedHistory = id;
        panes.history.id = undefined;
        panes.history.list.replaceChildren();
        byID("video-history-heading").hidden = true;
        byID("video-history-columns").hidden = true;
        for (const button of historyList.children) {
            button.setAttribute("aria-current", String(button.dataset.id === id));
        }
        if (id) native("videoShow", { id });
    }

    window.renderVideoHistory = records => {
        const signature = JSON.stringify(records);
        if (historySignature === signature) return;
        historySignature = signature;
        const fragment = document.createDocumentFragment();
        for (const record of records) {
            const item = button(record.title, "select", "entry");
            item.dataset.id = record.id;
            const meta = document.createElement("span");
            meta.className = "meta";
            meta.textContent = record.source + " · " + record.count + " 句";
            item.append(meta);
            fragment.append(item);
        }
        historyList.replaceChildren(fragment);
        byID("video-history-empty").hidden = Boolean(records.length);
        const selected = records.find(record => record.id === selectedHistory);
        const next = selected?.id ?? records[0]?.id;
        if (next === selectedHistory) {
            for (const button of historyList.children) {
                button.setAttribute("aria-current", String(button.dataset.id === next));
            }
            if (selected && panes.history.id === next) setHistoryTitle(panes.history, selected.title);
        } else selectHistory(next);
    };

    window.syncVideoRows = entries => {
        const loaded = new Map();
        for (const pane of Object.values(panes)) {
            if (pane.id) loaded.set(pane.id, new Map());
        }
        if (!loaded.size) return;
        for (const entry of entries) {
            for (const record of entry.origins) {
                const video = record.video;
                if (video?.lineIndex !== undefined) loaded.get(video.studyID)?.set(video.lineIndex, entry.id);
            }
        }
        for (const pane of Object.values(panes)) {
            const saved = loaded.get(pane.id);
            if (!saved) continue;
            let changed = false;
            for (const row of pane.list.children) {
                const link = row.querySelector('[data-video-action="open"]');
                const entry = saved.get(Number(row.dataset.index));
                if (entry !== link?.dataset.entry) {
                    delete row.dataset.decision;
                    rowActions(row, entry, false);
                    changed = true;
                }
            }
            if (changed) updateCount(pane);
        }
        updateActions();
    };

    function finishRow(data) {
        for (const [view, pane] of Object.entries(panes)) {
            if (data.id !== pane.id || (data.error && view !== data.view)) continue;
            const row = pane.list.children[data.index];
            if (data.source && view === "import") notice("按出处归档 · " + data.source);
            if (!row) {
                if (data.error && view === "import") notice(data.error, true);
                continue;
            }
            const focused = row.dataset.pending === "true" && row.contains(document.activeElement);
            delete row.dataset.pending;
            row.querySelector(".video-line-error")?.remove();
            if (data.error) {
                const message = document.createElement("span");
                message.className = "meta video-line-error";
                message.setAttribute("role", "alert");
                message.textContent = data.error;
                row.append(message);
                row.querySelectorAll("button").forEach(button => { button.disabled = false; });
            } else {
                rowActions(row, data.entry, data.ignored);
                updateCount(pane);
            }
            if (focused) row.querySelector("button")?.focus({ preventScroll: true });
        }
        updateActions();
    }

    window.receiveVideo = (event, payload) => {
        if (event === "videoWork") setBusy(payload);
        else if (event === "videoLoaded") drawTranscript(payload);
        else if (event === "videoRow") finishRow(payload);
        else if (event === "videoError") notice(payload, true);
        else if (event === "videoDeleted") {
            if (videoPlayback?.id === payload) native("stopPlayback", { token: videoPlayback.token });
            if (panes.import.id !== payload) return;
            panes.import.id = undefined;
            panes.import.title.hidden = true;
            panes.import.count.textContent = "";
            panes.import.list.replaceChildren();
            renderPlaybackControls(panes.import);
            updateActions();
        }
    };

    importForm.addEventListener("submit", event => {
        event.preventDefault();
        native("videoImport", request());
    });
    url.addEventListener("input", () => {
        if (retainedMetadata && url.value.trim() !== importedURL) {
            series.value = "";
            episode.value = "";
            retainedMetadata = false;
        }
        updateActions();
    });
    byID("video-cancel").addEventListener("click", () => native("videoCancel"));
    episodeForm.addEventListener("submit", event => {
        event.preventDefault();
        if (!apply.disabled) native("videoSource", { ...request(), id: panes.import.id, view: "import" });
    });
    historyList.addEventListener("click", event => {
        const target = event.target.closest("button[data-video-action='select']");
        if (target) selectHistory(target.dataset.id);
    });
    byID("video-history-website").addEventListener("click", () => {
        if (selectedHistory) native("videoOpenSource", { id: selectedHistory });
    });
    function historyContextMenu(event) {
        const row = event.target.closest("button[data-video-action='select']");
        if (!row) return;
        event.preventDefault();
        closeSidebarMenu();
        sidebarMenuTarget = row;
        const rename = document.createElement("button");
        rename.type = "button";
        rename.dataset.action = "renameVideoHistory";
        rename.dataset.id = row.dataset.id;
        rename.textContent = "重命名…";
        const remove = document.createElement("button");
        remove.type = "button";
        remove.className = "destructive";
        remove.dataset.action = "deleteVideoHistory";
        remove.dataset.id = row.dataset.id;
        remove.textContent = "删除提取历史…";
        sidebarMenu.replaceChildren(rename, remove);
        const rect = row.getBoundingClientRect();
        openContextMenu(event.clientX || rect.left, event.clientY || rect.bottom);
    }
    historyList.addEventListener("contextmenu", historyContextMenu);
    historyList.addEventListener("keydown", event => {
        if (event.key === "F10" && event.shiftKey) historyContextMenu(event);
    });
    document.addEventListener("keydown", event => {
        if (event.defaultPrevented || !videoPlayback || event.code !== "Space" ||
            event.metaKey || event.ctrlKey || event.altKey || event.shiftKey ||
            event.target.closest?.("input, textarea, select, [contenteditable], .menu") ||
            document.querySelector("dialog[open]")) return;
        event.preventDefault();
        if (!event.repeat) native("togglePlayback", { token: videoPlayback.token });
    });
    for (const [view, pane] of Object.entries(panes)) {
        pane.play.addEventListener("click", () => {
            if (!pane.id || !pane.list.children.length) return;
            if (videoPlayback?.id === pane.id) {
                native("togglePlayback", { token: videoPlayback.token });
                return;
            }
            const token = "video-" + ++playbackSequence;
            videoPlayback = { id: pane.id, token, index: 0, paused: false };
            for (const view of Object.values(panes)) renderPlaybackControls(view);
            native("videoPlay", { id: pane.id, token });
        });
        pane.stop.addEventListener("click", () => {
            if (videoPlayback?.id === pane.id) native("stopPlayback", { token: videoPlayback.token });
        });
        function speakRow(event) {
            const row = event.target.closest(".video-line");
            if (!pane.id || !row || event.target.closest("button")) return;
            event.preventDefault();
            native("videoSpeak", { id: pane.id, index: Number(row.dataset.index) });
        }
        pane.list.addEventListener("dblclick", speakRow);
        pane.list.addEventListener("keydown", event => {
            if (event.key === "Enter" && !event.repeat) speakRow(event);
        });
        pane.list.addEventListener("click", event => {
            const target = event.target.closest("button[data-video-action]");
            const row = target?.closest("[data-index]");
            if (!target || !row || row.dataset.pending || target.disabled) return;
            if (target.dataset.videoAction === "open") {
                native("videoOpenEntry", { id: target.dataset.entry, study: pane.id, index: Number(row.dataset.index) });
                return;
            }
            row.querySelector(".video-line-error")?.remove();
            row.dataset.pending = "true";
            row.querySelectorAll("button").forEach(button => { button.disabled = true; });
            const fields = view === "import" ? request() : {};
            native(target.dataset.videoAction === "save" ? "videoSave" : "videoIgnore",
                { ...fields, id: pane.id, index: Number(row.dataset.index), view });
        });
    }
})();
