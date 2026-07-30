const fs = require("fs");
const os = require("os");
const path = require("path");
const { CONFIG_FILE, DEFAULT_DEEPSEEK_MODEL } = require("./config");
const { appendLog } = require("./vault");

function loadConfig() {
  let config = {};

  const configPaths = [
    CONFIG_FILE,
    path.join(os.homedir(), ".japanese-capture", "config.json"),
  ];
  for (const cfgPath of configPaths) {
    if (fs.existsSync(cfgPath)) {
      try {
        config = { ...config, ...JSON.parse(fs.readFileSync(cfgPath, "utf8")) };
      } catch (_) {}
    }
  }

  return {
    deepseekApiKey: process.env.DEEPSEEK_API_KEY || config.deepseekApiKey || "",
    deepseekModel: process.env.DEEPSEEK_MODEL || config.deepseekModel || DEFAULT_DEEPSEEK_MODEL,
  };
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

function buildJapanesePrompt(text) {
  return [
    "请分析下面的日语内容，输出严格 JSON，不要 Markdown，不要代码块。",
    "JSON 字段必须是：type, kana, chinese, usage, breakdown。",
    "type 只能是 word、phrase、sentence。",
    "kana 写出整段内容的假名读法。",
    "chinese 写自然中文翻译。",
    "usage 用中文简要说明用法。",
    "如果是句子，breakdown 必须逐项拆分单词和语法；每项字段为 surface, kana, chinese, usage。标点符号（如 。 、 ， ！ ？ 等）不要单独拆分解释。",
    "如果同一个词出现多次且用法相同，只需列出一次；如果同一词有不同用法，则每一项都列出。",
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
    "如果同一个词出现多次且用法相同，只需列出一次；如果同一词有不同用法（如不同词性或不同含义），则每一项都列出。",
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
    ? "你是英语老师。你的任务是为中文母语者分析英语单词或句子，并且只输出严格 JSON。分析句子时，同一个词出现多次且用法相同则只列一次，不同用法则全部列出。"
    : "你是日语老师。你的任务是为中文母语者分析日语单词、短语或句子，并且只输出严格 JSON。分析句子时，同一个词出现多次且用法相同则只列一次，不同用法则全部列出。";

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

function dedupBreakdown(items, keyFn) {
  const seen = new Set();
  return items.filter((item) => {
    const key = keyFn(item);
    if (seen.has(key)) return false;
    seen.add(key);
    return true;
  });
}

function normalizeJapaneseAnalysis(input) {
  const type = ["word", "phrase", "sentence"].includes(input.type) ? input.type : "phrase";
  return {
    type,
    kana: String(input.kana || "").trim(),
    chinese: String(input.chinese || "").trim(),
    usage: String(input.usage || "").trim(),
    breakdown: Array.isArray(input.breakdown)
      ? dedupBreakdown(
          input.breakdown.map((item) => ({
            surface: String(item.surface || "").trim(),
            kana: String(item.kana || "").trim(),
            chinese: String(item.chinese || "").trim(),
            usage: String(item.usage || item.grammar || "").trim(),
          })).filter((item) => (item.surface || item.kana || item.chinese || item.usage) && !isPunctuationOnly(item)),
          (item) => `${item.surface}::${item.usage}`
        )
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
      ? dedupBreakdown(
          input.breakdown.map((item) => ({
            word: String(item.word || "").trim(),
            pos: String(item.pos || "").trim(),
            chinese: String(item.chinese || "").trim(),
          })).filter((item) => (item.word || item.pos || item.chinese) && !isPunctuationOnly(item)),
          (item) => `${item.word}::${item.pos}`
        )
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

module.exports = {
  loadConfig,
  detectLanguage,
  detectEnglishType,
  buildJapanesePrompt,
  buildEnglishWordPrompt,
  buildEnglishSentencePrompt,
  buildAnalysisPrompt,
  callDeepSeek,
  parseAnalysisJson,
  isPunctuationOnly,
  dedupBreakdown,
  normalizeJapaneseAnalysis,
  normalizeEnglishWordAnalysis,
  normalizeEnglishSentenceAnalysis,
  normalizeAnalysis,
};
