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

const HOST = process.env.JAPANESE_CAPTURE_HOST || "127.0.0.1";
const PORT = Number(process.env.JAPANESE_CAPTURE_PORT || 47321);
const VAULT_DIR =
  process.env.JAPANESE_CAPTURE_DIR ||
  path.join(os.homedir(), "Documents", "JapaneseChatGPTVault");

const VOCAB_FILE = path.join(VAULT_DIR, "vocabulary.md");
const RECORDS_FILE = path.join(VAULT_DIR, "records.jsonl");
const LOG_FILE = path.join(VAULT_DIR, "sync.log");
const CONFIG_FILE = path.join(__dirname, "config.local.json");
const DEFAULT_DEEPSEEK_MODEL = "deepseek-v4-flash";

function ensureVault() {
  fs.mkdirSync(VAULT_DIR, { recursive: true });
  if (!fs.existsSync(path.join(VAULT_DIR, ".git"))) {
    runGit(["init"]);
    runGit(["branch", "-M", "main"], { allowFailure: true });
  }
  ensureGitIdentity();
}

function ensureGitIdentity() {
  const name = runGit(["config", "--get", "user.name"], { allowFailure: true }).trim();
  const email = runGit(["config", "--get", "user.email"], { allowFailure: true }).trim();

  if (!name) runGit(["config", "user.name", "Japanese Capture"]);
  if (!email) runGit(["config", "user.email", "japanese-capture@local"]);
}

function appendLog(message, error) {
  fs.mkdirSync(VAULT_DIR, { recursive: true });
  const lines = [`[${new Date().toISOString()}] ${message}`];
  if (error) {
    lines.push(String(error.stdout || "").trim());
    lines.push(String(error.stderr || error.message || error).trim());
  }
  fs.appendFileSync(LOG_FILE, `${lines.filter(Boolean).join("\n")}\n`, "utf8");
}

function runGit(args, options = {}) {
  try {
    return execFileSync("git", args, {
      cwd: VAULT_DIR,
      encoding: "utf8",
      stdio: ["ignore", "pipe", "pipe"],
    });
  } catch (error) {
    if (options.allowFailure) return "";
    throw error;
  }
}

function gitRemoteExists() {
  try {
    const remote = runGit(["remote", "get-url", "origin"]);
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
      appendLog("Failed to read config.local.json.", error);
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

function markdownMetadataLines(record) {
  return [
    `  - App: ${record.appName || "Unknown"}`,
    `  - Window: ${record.windowTitle || "Unknown"}`,
    `  - Captured: ${record.capturedAt}`,
  ];
}

function markdownAnalysisLines(analysis) {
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

function markdownEntry(record, includeHeading, prependBlankLine, analysis = null) {
  const date = record.capturedAt.slice(0, 10);
  const text = escapeMarkdownLine(record.text);
  const lines = [
    `<!-- capture:${record.captureId} -->`,
    `- ${text}`,
    ...markdownAnalysisLines(analysis),
    ...markdownMetadataLines(record),
    `<!-- /capture:${record.captureId} -->`,
    "",
  ];

  if (includeHeading) {
    lines.unshift(`## ${date}`, "");
  }

  return `${prependBlankLine ? "\n" : ""}${lines.join("\n")}`;
}

function commitVault(message) {
  let git = { committed: false, pushed: false, pushAttempted: false };
  try {
    const gitFiles = ["vocabulary.md", "records.jsonl", "sync.log"].filter((file) =>
      fs.existsSync(path.join(VAULT_DIR, file))
    );
    if (gitFiles.length > 0) runGit(["add", ...gitFiles]);
    const status = runGit(["status", "--porcelain"]);
    if (status.trim()) {
      runGit(["commit", "-m", message]);
      git.committed = true;
    }
  } catch (error) {
    appendLog("Git commit failed.", error);
    git.commitError = shortGitError(error);
  }

  if (!git.commitError && gitRemoteExists()) {
    git.pushAttempted = true;
    try {
      runGit(["push", "origin", "main"]);
      git.pushed = true;
    } catch (error) {
      appendLog("Git push failed.", error);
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

  ensureVault();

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

  const existingVocabulary = fs.existsSync(VOCAB_FILE) ? fs.readFileSync(VOCAB_FILE, "utf8") : "";
  const includeHeading = !contentHasDateHeading(existingVocabulary, record.capturedAt.slice(0, 10));
  const prependBlankLine = includeHeading && existingVocabulary.trim().length > 0;
  fs.appendFileSync(VOCAB_FILE, markdownEntry(record, includeHeading, prependBlankLine), "utf8");
  fs.appendFileSync(RECORDS_FILE, `${JSON.stringify(record)}\n`, "utf8");

  const git = commitVault(`Add Japanese capture ${record.capturedAt.slice(0, 16).replace("T", " ")}`);

  if (options.analyze !== false) {
    setImmediate(() => analyzeAndUpdate(record, options).catch((error) => {
      appendLog(`DeepSeek analysis failed for ${record.captureId}.`, error);
      commitVault(`Log DeepSeek analysis failure ${record.capturedAt.slice(0, 16).replace("T", " ")}`);
    }));
  }

  return { ok: true, record, analysisQueued: options.analyze !== false, files: { vocabulary: VOCAB_FILE, records: RECORDS_FILE }, git };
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

function buildAnalysisPrompt(text) {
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

async function callDeepSeek(text, config = loadConfig()) {
  if (!config.deepseekApiKey) {
    const error = new Error("DEEPSEEK_API_KEY is not configured. Skipped analysis.");
    error.skipAnalysis = true;
    throw error;
  }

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
          content: "你是日语老师。你的任务是为中文母语者分析日语单词、短语或句子，并且只输出严格 JSON。",
        },
        { role: "user", content: buildAnalysisPrompt(text) },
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
  return normalizeAnalysis(parseAnalysisJson(content));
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
  const text = (item.surface || item.kana || "").trim();
  return text && /^[。、，！？…〜「」『』（）．・\s]+$/.test(text);
}

function normalizeAnalysis(input) {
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

function replaceCaptureBlock(record, analysis) {
  const content = fs.readFileSync(VOCAB_FILE, "utf8");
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
  fs.writeFileSync(VOCAB_FILE, nextContent, "utf8");
}

async function analyzeAndUpdate(record, options = {}) {
  ensureVault();
  const analyzer = options.analyzer || callDeepSeek;
  const analysis = normalizeAnalysis(await analyzer(record.text));
  replaceCaptureBlock(record, analysis);
  fs.appendFileSync(RECORDS_FILE, `${JSON.stringify({ ...record, analysisStatus: "completed", analysis })}\n`, "utf8");
  const git = commitVault(`Analyze Japanese capture ${record.capturedAt.slice(0, 16).replace("T", " ")}`);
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
      ensureVault();
      return sendJson(res, 200, { ok: true, vaultDir: VAULT_DIR });
    }

    if (req.method === "POST" && req.url === "/capture") {
      const input = await readJson(req);
      const result = saveRecord(input);
      return sendJson(res, 200, result);
    }

    sendJson(res, 404, { ok: false, error: "Not found." });
  } catch (error) {
    const statusCode = error.statusCode || 500;
    if (statusCode >= 500) appendLog("Save failed.", error);
    sendJson(res, statusCode, { ok: false, error: error.message || "Unknown error." });
  }
});

if (require.main === module) {
  server.listen(PORT, HOST, () => {
    ensureVault();
    console.log(`Japanese capture service listening at http://${HOST}:${PORT}`);
    console.log(`Vault: ${VAULT_DIR}`);
  });
}

module.exports = {
  analyzeAndUpdate,
  callDeepSeek,
  saveRecord,
  server,
  VAULT_DIR,
  VOCAB_FILE,
  RECORDS_FILE,
  LOG_FILE,
};
