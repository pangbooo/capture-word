const http = require("http");
const fs = require("fs");
const crypto = require("crypto");
const path = require("path");

const { HOST, PORT, JA_VAULT_DIR, EN_VAULT_DIR, HOTKEY, getVaultDir, getVocabFile, getRecordsFile, getLogFile } = require("./lib/config");
const { ensureVault, commitVault, appendLog } = require("./lib/vault");
const { contentHasDateHeading, markdownEntry } = require("./lib/markdown");
const { detectLanguage, callDeepSeek, normalizeAnalysis } = require("./lib/analysis");

const commonEnglishWords = new Set([
  "a", "an", "the", "and", "or", "but", "as", "at", "by", "for",
  "from", "in", "of", "on", "to", "with",
  "i", "you", "he", "she", "it", "we", "they", "me", "him", "her", "us", "them",
  "my", "your", "his", "its", "our", "their",
  "this", "that", "these", "those",
  "am", "is", "are", "was", "were", "be", "been", "being",
  "does", "did", "has", "had", "could", "would", "should",
  "who", "whom", "whose", "what", "which", "when", "where", "why", "how",
  "yours", "hers", "ours", "theirs",
  "myself", "yourself", "himself", "herself", "itself", "ourselves", "yourselves", "themselves",
  "if", "because", "so", "nor", "than", "whether", "although", "unless",
]);

const japaneseBoundary = /[\p{Script=Han}\p{Script=Hiragana}\p{Script=Katakana}ー、。！？：；「」『』【】（）]/u;

function normalizeCaptureText(text) {
  return text.trim().replace(/(?<!\s)\s*[\r\n\u2028\u2029]\s*/gu, (lineBreak, offset, source) => {
    const before = source.slice(Math.max(0, offset - 2), offset);
    const nextOffset = offset + lineBreak.length;
    const left = [...before].at(-1);
    const [right] = source.slice(nextOffset, nextOffset + 2);

    if (japaneseBoundary.test(left) || japaneseBoundary.test(right)) return "";
    if ("[({".includes(left) || ",.!?;:])}".includes(right)) return "";
    if (/\p{L}-$/u.test(before) && /\p{L}/u.test(right)) return "";
    return " ";
  });
}

function saveRecord(input, options = {}) {
  const text = normalizeCaptureText(String(input.text || ""));
  if (!text) {
    const error = new Error("No selected text.");
    error.statusCode = 400;
    throw error;
  }

  const word = text.replace(/^\p{P}+|\p{P}+$/gu, "");
  if (word !== "IT" && word !== "US" && commonEnglishWords.has(word.toLowerCase())) {
    return { ok: true, skipped: true, reason: "common-word", analysisQueued: false };
  }

  const record = {
    captureId: input.captureId || crypto.randomUUID(),
    text,
    appName: String(input.appName || "Unknown").trim() || "Unknown",
    windowTitle: String(input.windowTitle || "Unknown").trim() || "Unknown",
    capturedAt: input.capturedAt
      ? new Date(input.capturedAt).toISOString()
      : new Date().toISOString(),
    analysisStatus: "pending",
  };
  record.language = detectLanguage(record.text);
  const lang = record.language;

  ensureVault(lang);

  const vocabFile = path.resolve(getVocabFile(lang));
  const recordsFile = getRecordsFile(lang);
  const existingVocabulary = fs.existsSync(vocabFile) ? fs.readFileSync(vocabFile, "utf8") : "";
  const includeHeading = !contentHasDateHeading(existingVocabulary, record.capturedAt.slice(0, 10));
  const prependBlankLine = includeHeading && existingVocabulary.trim().length > 0;
  fs.appendFileSync(vocabFile, markdownEntry(record, includeHeading, prependBlankLine), "utf8");
  fs.appendFileSync(recordsFile, `${JSON.stringify(record)}\n`, "utf8");

  const langLabel = lang === "english" ? "English" : "Japanese";
  const git = commitVault(`Add ${langLabel} capture ${record.capturedAt.slice(0, 16).replace("T", " ")}`, lang);

  if (options.analyze !== false) {
    setImmediate(() => analyzeAndUpdate(record, options).catch((error) => {
      appendLog(`DeepSeek analysis failed for ${record.captureId}.`, error, lang);
      commitVault(`Log DeepSeek analysis failure ${record.capturedAt.slice(0, 16).replace("T", " ")}`, lang);
    }));
  }

  return { ok: true, record, analysisQueued: options.analyze !== false, files: { vocabulary: vocabFile, records: recordsFile }, git };
}

function replaceCaptureBlock(record, analysis) {
  const lang = record.language;
  const vocabFile = getVocabFile(lang);
  const content = fs.readFileSync(vocabFile, "utf8");
  const start = `<!-- capture:${record.captureId} -->`;
  const end = `<!-- /capture:${record.captureId} -->`;
  const startIndex = content.indexOf(start);
  const endIndex = content.indexOf(end, startIndex);
  if (startIndex === -1 || endIndex === -1) {
    throw new Error(`Cannot find capture block ${record.captureId}.`);
  }

  const blockEnd = endIndex + end.length;
  const replacement = markdownEntry(record, false, false, analysis).trimEnd();
  const nextContent = `${content.slice(0, startIndex)}${replacement}${content.slice(blockEnd)}`;
  fs.writeFileSync(vocabFile, nextContent, "utf8");
}

async function analyzeAndUpdate(record, options = {}) {
  const lang = record.language;
  ensureVault(lang);
  const analyzer = options.analyzer || callDeepSeek;
  const analysis = normalizeAnalysis(await analyzer(record.text), lang);
  replaceCaptureBlock(record, analysis);
  const recordsFile = getRecordsFile(lang);
  fs.appendFileSync(recordsFile, `${JSON.stringify({ ...record, analysisStatus: "completed", analysis })}\n`, "utf8");
  const langLabel = lang === "english" ? "English" : "Japanese";
  const git = commitVault(`Analyze ${langLabel} capture ${record.capturedAt.slice(0, 16).replace("T", " ")}`, lang);
  return { analysis, git };
}

function readJson(req) {
  return new Promise((resolve, reject) => {
    let body = "";
    req.setEncoding("utf8");
    req.on("data", (chunk) => {
      body += chunk;
      if (body.length > 1024 * 1024) {
        reject(Object.assign(new Error("Request body too large."), { statusCode: 413 }));
        req.destroy();
      }
    });
    req.on("end", () => {
      try {
        resolve(body ? JSON.parse(body) : {});
      } catch (_error) {
        reject(Object.assign(new Error("Invalid JSON."), { statusCode: 400 }));
      }
    });
    req.on("error", reject);
  });
}

function sendJson(res, statusCode, payload) {
  const body = JSON.stringify(payload);
  res.writeHead(statusCode, {
    "Content-Type": "application/json; charset=utf-8",
    "Content-Length": Buffer.byteLength(body),
  });
  res.end(body);
}

const server = http.createServer(async (req, res) => {
  try {
    if (req.method === "GET" && req.url === "/health") {
      ensureVault("japanese");
      ensureVault("english");
      return sendJson(res, 200, { ok: true, jaVaultDir: JA_VAULT_DIR, enVaultDir: EN_VAULT_DIR, hotkey: HOTKEY });
    }

    if (req.method === "POST" && req.url === "/capture") {
      const input = await readJson(req);
      const result = saveRecord(input);
      return sendJson(res, 200, result);
    }

    sendJson(res, 404, { ok: false, error: "Not found." });
  } catch (error) {
    const statusCode = error.statusCode || 500;
    if (statusCode >= 500) appendLog("Save failed.", error, "japanese");
    sendJson(res, statusCode, { ok: false, error: error.message || "Unknown error." });
  }
});

if (require.main === module) {
  server.listen(PORT, HOST, () => {
    ensureVault("japanese");
    ensureVault("english");
    console.log(`Japanese capture service listening at http://${HOST}:${PORT}`);
    console.log(`Japanese vault: ${JA_VAULT_DIR}`);
    console.log(`English vault: ${EN_VAULT_DIR}`);
    console.log(`Hotkey: ${HOTKEY}`);
  });
}

module.exports = {
  analyzeAndUpdate,
  callDeepSeek,
  saveRecord,
  server,
  getVaultDir,
  getVocabFile,
  getRecordsFile,
  getLogFile,
  JA_VAULT_DIR,
  EN_VAULT_DIR,
};
