const http = require("http");
const fs = require("fs");
const os = require("os");
const path = require("path");
const crypto = require("crypto");
const { execFileSync } = require("child_process");

(function loadEnvFile() {
  const envPath = path.join(__dirname, ".env");
  if (!fs.existsSync(envPath)) return;
  const lines = fs.readFileSync(envPath, "utf8").split(/\r?\n/);
  for (const line of lines) {
    const trimmed = line.trim();
    if (!trimmed || trimmed.startsWith("#")) continue;
    const eqIndex = trimmed.indexOf("=");
    if (eqIndex === -1) continue;
    const key = trimmed.slice(0, eqIndex).trim();
    const value = trimmed.slice(eqIndex + 1).trim();
    if (!process.env[key]) process.env[key] = value;
  }
})();

(function loadConfigFile() {
  const configPath = path.join(__dirname, "config.local.json");
  if (!fs.existsSync(configPath)) return;
  try {
    const config = JSON.parse(fs.readFileSync(configPath, "utf8"));
    const expandHome = (p) => p.replace(/^~(?=$|\/)/, os.homedir());
    if (config.jaCaptureDir && !process.env.JAPANESE_CAPTURE_DIR) process.env.JAPANESE_CAPTURE_DIR = expandHome(config.jaCaptureDir);
    if (config.enCaptureDir && !process.env.EN_CAPTURE_DIR) process.env.EN_CAPTURE_DIR = expandHome(config.enCaptureDir);
    if (config.hotkey && !process.env.JAPANESE_CAPTURE_HOTKEY) process.env.JAPANESE_CAPTURE_HOTKEY = config.hotkey;
  } catch (_) {}
})();

const HOST = process.env.JAPANESE_CAPTURE_HOST || "127.0.0.1";
const PORT = Number(process.env.JAPANESE_CAPTURE_PORT || 47321);
const JA_VAULT_DIR =
  process.env.JAPANESE_CAPTURE_DIR ||
  path.join(os.homedir(), "Documents", "JapaneseChatGPTVault");
const EN_VAULT_DIR =
  process.env.EN_CAPTURE_DIR ||
  path.join(os.homedir(), "Documents", "EnglishCaptureVault");
const HOTKEY = process.env.JAPANESE_CAPTURE_HOTKEY || "cmd+J";
const CONFIG_FILE = path.join(__dirname, "config.local.json");
const DEFAULT_DEEPSEEK_MODEL = "deepseek-v4-flash";

function getVaultDir(language) {
  return language === "english" ? EN_VAULT_DIR : JA_VAULT_DIR;
}

function getVocabFile(language) {
  return path.join(getVaultDir(language), "vocabulary.md");
}

function getRecordsFile(language) {
  return path.join(getVaultDir(language), "records.jsonl");
}

function getLogFile(language) {
  return path.join(getVaultDir(language), "sync.log");
}

function ensureVault(language) {
  const vaultDir = getVaultDir(language);
  fs.mkdirSync(vaultDir, { recursive: true });
  if (!fs.existsSync(path.join(vaultDir, ".git"))) {
    runGit(["init"], language);
    runGit(["branch", "-M", "main"], language, { allowFailure: true });
  }
  ensureGitIdentity(language);
}

function ensureGitIdentity(language) {
  const name = runGit(["config", "--get", "user.name"], language, { allowFailure: true }).trim();
  const email = runGit(["config", "--get", "user.email"], language, { allowFailure: true }).trim();

  if (!name) runGit(["config", "user.name", "Japanese Capture"], language);
  if (!email) runGit(["config", "user.email", "japanese-capture@local"], language);
}

function appendLog(message, error, language) {
  const vaultDir = getVaultDir(language || "japanese");
  const logFile = getLogFile(language || "japanese");
  fs.mkdirSync(vaultDir, { recursive: true });
  const lines = [`[${new Date().toISOString()}] ${message}`];
  if (error) {
    lines.push(String(error.stdout || "").trim());
    lines.push(String(error.stderr || error.message || error).trim());
  }
  fs.appendFileSync(logFile, `${lines.filter(Boolean).join("\n")}\n`, "utf8");
}

function runGit(args, language, options = {}) {
  const vaultDir = getVaultDir(language);
  try {
    return execFileSync("git", args, {
      cwd: vaultDir,
      encoding: "utf8",
      stdio: ["ignore", "pipe", "pipe"],
    });
  } catch (error) {
    if (options.allowFailure) return "";
    throw error;
  }
}

function gitRemoteExists(language) {
  try {
    const remote = runGit(["remote", "get-url", "origin"], language);
    return remote.trim().length > 0;
  } catch (_error) {
    return false;
  }
}

function loadConfig() {
  let config = {};
  if (fs.existsSync(CONFIG_FILE)) {
    try {
      config = JSON.parse(fs.readFileSync(CONFIG_FILE, "utf8"));
    } catch (error) {
      appendLog("Failed to read config.local.json.", error, "japanese");
    }
  }

  return {
    deepseekApiKey: process.env.DEEPSEEK_API_KEY || config.deepseekApiKey || "",
    deepseekModel: process.env.DEEPSEEK_MODEL || config.deepseekModel || DEFAULT_DEEPSEEK_MODEL,
  };
}

function escapeMarkdownLine(text) {
  return String(text)
    .replace(/\r\n/g, "\n")
    .replace(/\r/g, "\n")
    .split("\n")
    .map((line, index) => (index === 0 ? line : `  ${line}`))
    .join("\n");
}

function contentHasDateHeading(content, date) {
  return content.split(/\r?\n/).some((line) => line.trim() === `## ${date}`);
}

function formatType(type) {
  if (type === "word") return "单词";
  if (type === "phrase") return "短语";
  if (type === "sentence") return "句子";
  return type || "未知";
}

function detectLanguage(text) {
  let cjk = 0;
  for (const ch of text) {
    const code = ch.codePointAt(0);
    if (
      (code >= 0x4e00 && code <= 0x9fff) ||
      (code >= 0x3040 && code <= 0x309f) ||
      (code >= 0x30a0 && code <= 0x30ff)
    ) {
      cjk++;
    }
  }
  const total = text.replace(/\s/g, "").length;
  if (total === 0) return "english";
  return cjk / total >= 0.15 ? "japanese" : "english";
}

function detectEnglishType(text) {
  const tokens = text.trim().split(/\s+/);
  return tokens.length === 1 ? "word" : "sentence";
}

function markdownMetadataLines(record) {
  return [
    `  - App: ${record.appName || "Unknown"}`,
    `  - Window: ${record.windowTitle || "Unknown"}`,
    `  - Captured: ${record.capturedAt}`,
  ];
}

function markdownJapaneseAnalysisLines(analysis) {
  if (!analysis) return ["  - 分析: pending"];

  const lines = [
    `  - 假名: ${analysis.kana || ""}`,
    `  - 中文: ${analysis.chinese || ""}`,
    `  - 类型: ${formatType(analysis.type)}`,
  ];

  if (analysis.usage) {
    lines.push(`  - 用法: ${analysis.usage}`);
  }

  if (Array.isArray(analysis.breakdown) && analysis.breakdown.length > 0) {
    lines.push("  - 语法拆分:");
    for (const item of analysis.breakdown) {
      const surface = item.surface || "";
      const kana = item.kana || "";
      const chinese = item.chinese || "";
      const usage = item.usage || item.grammar || "";
      lines.push(`    - ${surface} / ${kana}: ${[chinese, usage].filter(Boolean).join("，")}`);
    }
  }

  return lines;
}

function markdownEnglishWordAnalysisLines(analysis) {
  const lines = [
    `  - 词性: ${analysis.pos || ""}`,
    `  - 中文: ${analysis.chinese || ""}`,
  ];
  if (Array.isArray(analysis.exampleSentences) && analysis.exampleSentences.length > 0) {
    lines.push("  - 常用例句:");
    for (const s of analysis.exampleSentences) {
      lines.push(`    - ${s.english || ""}`);
      if (s.chinese) lines.push(`      ${s.chinese}`);
    }
  }
  return lines;
}

function markdownEnglishSentenceAnalysisLines(analysis) {
  const lines = [
    `  - 中文: ${analysis.chinese || ""}`,
  ];
  if (Array.isArray(analysis.breakdown) && analysis.breakdown.length > 0) {
    lines.push("  - 语法分析:");
    for (const item of analysis.breakdown) {
      const word = item.word || "";
      const pos = item.pos || "";
      const chinese = item.chinese || "";
      lines.push(`    - ${word} / ${pos}: ${chinese}`);
    }
  }
  return lines;
}

function markdownAnalysisLines(analysis, language) {
  if (!analysis) return ["  - 分析: pending"];
  if (language === "english") {
    if (analysis.pos || analysis.exampleSentences) {
      return markdownEnglishWordAnalysisLines(analysis);
    }
    return markdownEnglishSentenceAnalysisLines(analysis);
  }
  return markdownJapaneseAnalysisLines(analysis);
}

function markdownEntry(record, includeHeading, prependBlankLine, analysis = null) {
  const date = record.capturedAt.slice(0, 10);
  const text = escapeMarkdownLine(record.text);
  const lines = [
    `<!-- capture:${record.captureId} -->`,
    `- ${text}`,
    ...markdownAnalysisLines(analysis, record.language),
    ...markdownMetadataLines(record),
    `<!-- /capture:${record.captureId} -->`,
    "",
  ];

  if (includeHeading) {
    lines.unshift(`## ${date}`, "");
  }

  return `${prependBlankLine ? "\n" : ""}${lines.join("\n")}`;
}

function commitVault(message, language) {
  const vaultDir = getVaultDir(language);
  let git = { committed: false, pushed: false, pushAttempted: false };
  try {
    const gitFiles = ["vocabulary.md", "records.jsonl", "sync.log"].filter((file) =>
      fs.existsSync(path.join(vaultDir, file))
    );
    if (gitFiles.length > 0) runGit(["add", ...gitFiles], language);
    const status = runGit(["status", "--porcelain"], language);
    if (status.trim()) {
      runGit(["commit", "-m", message], language);
      git.committed = true;
    }
  } catch (error) {
    appendLog("Git commit failed.", error, language);
    git.commitError = shortGitError(error);
  }

  if (!git.commitError && gitRemoteExists(language)) {
    git.pushAttempted = true;
    try {
      runGit(["push", "origin", "main"], language);
      git.pushed = true;
    } catch (error) {
      appendLog("Git push failed.", error, language);
      git.pushError = shortGitError(error);
    }
  }

  return git;
}

function saveRecord(input, options = {}) {
  const text = String(input.text || "").trim();
  if (!text) {
    const error = new Error("No selected text.");
    error.statusCode = 400;
    throw error;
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

  const vocabFile = getVocabFile(lang);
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

function shortGitError(error) {
  const text = [error.stderr, error.stdout, error.message].filter(Boolean).join("\n").trim();
  return text.split("\n").filter(Boolean).slice(-3).join(" ");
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

function buildJapanesePrompt(text) {
  return [
    "请分析下面的日语内容，输出严格 JSON，不要 Markdown，不要代码块。",
    "JSON 字段必须是：type, kana, chinese, usage, breakdown。",
    "type 只能是 word、phrase、sentence。",
    "kana 写出整段内容的假名读法。",
    "chinese 写自然中文翻译。",
    "usage 用中文简要说明用法。",
    "如果是句子，breakdown 必须逐项拆分单词和语法；每项字段为 surface, kana, chinese, usage。标点符号（如 。 、 ， ！ ？ 等）不要单独拆分解释。",
    "如果是单词或短语，breakdown 可以是空数组。",
    "",
    `日语内容：${text}`,
  ].join("\n");
}

function buildEnglishWordPrompt(text) {
  return [
    "请分析下面的英语单词，输出严格 JSON，不要 Markdown，不要代码块。",
    "JSON 字段必须是：type, pos, chinese, exampleSentences。",
    "type 固定为 \"word\"。",
    "pos 是词性（如 noun, verb, adjective, adverb, preposition, conjunction, pronoun 等）。",
    "chinese 写自然的中文释义。",
    "exampleSentences 是 2-3 个常用例句，每项字段为 english 和 chinese。",
    "",
    `英语单词：${text}`,
  ].join("\n");
}

function buildEnglishSentencePrompt(text) {
  return [
    "请分析下面的英语句子，输出严格 JSON，不要 Markdown，不要代码块。",
    "JSON 字段必须是：type, chinese, breakdown。",
    "type 固定为 \"sentence\"。",
    "chinese 写自然的中文翻译。",
    "如果句子非常简单（短问候、常见短语、3个词以内），直接给出翻译即可，breakdown 设为空数组 []。",
    "对于更复杂的句子，breakdown 必须逐词分析，每项字段为 word, pos, chinese。",
    "标点符号不要单独拆分。",
    "",
    `英语句子：${text}`,
  ].join("\n");
}

function buildAnalysisPrompt(text, language) {
  if (language === "english") {
    return detectEnglishType(text) === "word"
      ? buildEnglishWordPrompt(text)
      : buildEnglishSentencePrompt(text);
  }
  return buildJapanesePrompt(text);
}

async function callDeepSeek(text, config = loadConfig()) {
  if (!config.deepseekApiKey) {
    const error = new Error("DEEPSEEK_API_KEY is not configured. Skipped analysis.");
    error.skipAnalysis = true;
    throw error;
  }

  const language = detectLanguage(text);
  const systemContent = language === "english"
    ? "你是英语老师。你的任务是为中文母语者分析英语单词或句子，并且只输出严格 JSON。"
    : "你是日语老师。你的任务是为中文母语者分析日语单词、短语或句子，并且只输出严格 JSON。";

  const response = await fetch("https://api.deepseek.com/chat/completions", {
    method: "POST",
    headers: {
      "Content-Type": "application/json",
      Authorization: `Bearer ${config.deepseekApiKey}`,
    },
    body: JSON.stringify({
      model: config.deepseekModel || DEFAULT_DEEPSEEK_MODEL,
      messages: [
        {
          role: "system",
          content: systemContent,
        },
        { role: "user", content: buildAnalysisPrompt(text, language) },
      ],
      response_format: { type: "json_object" },
      thinking: { type: "disabled" },
      stream: false,
    }),
  });

  const body = await response.text();
  if (!response.ok) {
    throw new Error(`DeepSeek API failed: ${response.status} ${body}`);
  }

  const json = JSON.parse(body);
  const content = json.choices?.[0]?.message?.content || "";
  return normalizeAnalysis(parseAnalysisJson(content), language);
}

function parseAnalysisJson(content) {
  const trimmed = String(content || "").trim();
  if (!trimmed) throw new Error("DeepSeek returned empty content.");

  try {
    return JSON.parse(trimmed);
  } catch (_error) {
    const match = trimmed.match(/\{[\s\S]*\}/);
    if (match) return JSON.parse(match[0]);
    throw new Error(`DeepSeek returned invalid JSON: ${trimmed.slice(0, 300)}`);
  }
}

function isPunctuationOnly(item) {
  const text = (item.word || item.surface || item.kana || "").trim();
  if (!text) return true;
  return /^[。、，！？…〜「」『』（）．・.,!?;:'"()\[\]{}…—\-–\s]+$/.test(text);
}

function normalizeJapaneseAnalysis(input) {
  const type = ["word", "phrase", "sentence"].includes(input.type) ? input.type : "phrase";
  return {
    type,
    kana: String(input.kana || "").trim(),
    chinese: String(input.chinese || "").trim(),
    usage: String(input.usage || "").trim(),
    breakdown: Array.isArray(input.breakdown)
      ? input.breakdown.map((item) => ({
          surface: String(item.surface || "").trim(),
          kana: String(item.kana || "").trim(),
          chinese: String(item.chinese || "").trim(),
          usage: String(item.usage || item.grammar || "").trim(),
        })).filter((item) => (item.surface || item.kana || item.chinese || item.usage) && !isPunctuationOnly(item))
      : [],
  };
}

function normalizeEnglishWordAnalysis(input) {
  return {
    type: "word",
    pos: String(input.pos || "").trim(),
    chinese: String(input.chinese || "").trim(),
    exampleSentences: Array.isArray(input.exampleSentences)
      ? input.exampleSentences.map((s) => ({
          english: String(s.english || "").trim(),
          chinese: String(s.chinese || "").trim(),
        })).filter((s) => s.english || s.chinese)
      : [],
  };
}

function normalizeEnglishSentenceAnalysis(input) {
  return {
    type: "sentence",
    chinese: String(input.chinese || "").trim(),
    breakdown: Array.isArray(input.breakdown)
      ? input.breakdown.map((item) => ({
          word: String(item.word || "").trim(),
          pos: String(item.pos || "").trim(),
          chinese: String(item.chinese || "").trim(),
        })).filter((item) => (item.word || item.pos || item.chinese) && !isPunctuationOnly(item))
      : [],
  };
}

function normalizeAnalysis(input, language) {
  if (language === "english") {
    if (input.pos || input.exampleSentences) {
      return normalizeEnglishWordAnalysis(input);
    }
    return normalizeEnglishSentenceAnalysis(input);
  }
  return normalizeJapaneseAnalysis(input);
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
