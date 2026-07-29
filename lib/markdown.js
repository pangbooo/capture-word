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

module.exports = {
  escapeMarkdownLine,
  contentHasDateHeading,
  formatType,
  markdownMetadataLines,
  markdownJapaneseAnalysisLines,
  markdownEnglishWordAnalysisLines,
  markdownEnglishSentenceAnalysisLines,
  markdownAnalysisLines,
  markdownEntry,
};
