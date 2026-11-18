const assert = require("assert");
const fs = require("fs");
const os = require("os");
const path = require("path");
const { execFileSync } = require("child_process");

const jaTempDir = fs.mkdtempSync(path.join(os.tmpdir(), "japanese-capture-ja-"));
const enTempDir = fs.mkdtempSync(path.join(os.tmpdir(), "japanese-capture-en-"));
process.env.JAPANESE_CAPTURE_DIR = jaTempDir;
process.env.EN_CAPTURE_DIR = enTempDir;

const { analyzeAndUpdate, saveRecord, getVaultDir, getVocabFile, getRecordsFile } = require("./server");

for (const text of [
  "the", " A. ", "„AND“", "with", "(an)\n!", "I", "THEY", "it", "us", "our", "those",
  "is", "could", "WHO?", "hers", "myself", "unless",
]) {
  assert.deepStrictEqual(saveRecord({ text }), {
    ok: true, skipped: true, reason: "common-word", analysisQueued: false,
  });
}
assert.deepStrictEqual(fs.readdirSync(enTempDir), []);
assert.deepStrictEqual(fs.readdirSync(jaTempDir), []);

// --- Japanese capture tests ---

const result = saveRecord({
  text: "これは\r\n  テストです\n。",
  appName: "Test App",
  windowTitle: "Test Window",
  capturedAt: "2026-07-27T01:23:45.000Z",
}, { analyze: false });

const secondResult = saveRecord({
  text: "二つ目のテストです。",
  appName: "Test App",
  windowTitle: "Test Window",
  capturedAt: "2026-07-27T02:23:45.000Z",
}, { analyze: false });

assert.equal(result.ok, true);
assert.equal(secondResult.ok, true);
assert.equal(result.record.text, "これはテストです。");
assert(result.record.captureId);

let jaVocab = fs.readFileSync(getVocabFile("japanese"), "utf8");
let jaRecords = fs.readFileSync(getRecordsFile("japanese"), "utf8");
const jaGitDirExists = fs.existsSync(path.join(getVaultDir("japanese"), ".git"));
let jaGitLog = execFileSync("git", ["log", "--oneline"], { cwd: getVaultDir("japanese"), encoding: "utf8" });
let jaDateHeadingCount = (jaVocab.match(/^## 2026-07-27$/gm) || []).length;

assert(jaVocab.includes("## 2026-07-27"));
assert(jaVocab.includes(`<!-- capture:${result.record.captureId} -->`));
assert(jaVocab.includes("- これはテストです。"));
assert(jaVocab.includes("- 二つ目のテストです。"));
assert(jaVocab.includes("  - 分析: pending"));
assert(jaVocab.includes("  - App: Test App"));
assert(jaRecords.includes("\"text\":\"これはテストです。\""));
assert(jaRecords.includes("\"text\":\"二つ目のテストです。\""));
assert.equal(jaDateHeadingCount, 1);
assert(jaGitDirExists);
assert(jaGitLog.includes("Add Japanese capture 2026-07-27 02:23"));

// --- English capture tests (analyze:false) ---

const enWordResult = saveRecord({
  text: "ubiquitous",
  appName: "Test App",
  windowTitle: "Test Window",
  capturedAt: "2026-07-27T03:00:00.000Z",
}, { analyze: false });

assert.equal(enWordResult.ok, true);
assert.equal(enWordResult.record.language, "english");
assert.equal(enWordResult.record.text, "ubiquitous");

// EN vault git should be initialized after first English capture
const enGitDirExists = fs.existsSync(path.join(getVaultDir("english"), ".git"));
assert(enGitDirExists);

const enSentenceResult = saveRecord({
  text: "The quick brown\r\n fox jumps over\n\n the lazy dog\n.",
  appName: "Test App",
  windowTitle: "Test Window",
  capturedAt: "2026-07-27T03:01:00.000Z",
}, { analyze: false });

assert.equal(enSentenceResult.ok, true);
assert.equal(enSentenceResult.record.language, "english");
assert.equal(enSentenceResult.record.text, "The quick brown fox jumps over the lazy dog.");

const enSimpleResult = saveRecord({
  text: "Thank you very much",
  appName: "Test App",
  windowTitle: "Test Window",
  capturedAt: "2026-07-27T03:02:00.000Z",
}, { analyze: false });

assert.equal(enSimpleResult.ok, true);
assert.equal(enSimpleResult.record.language, "english");

// Verify language detection
const jaTextResult = saveRecord({
  text: "こんにちは",
  appName: "Test App",
  windowTitle: "Test Window",
  capturedAt: "2026-07-27T03:03:00.000Z",
}, { analyze: false });
assert.equal(jaTextResult.record.language, "japanese");

const enTextResult = saveRecord({
  text: "hello world",
  appName: "Test App",
  windowTitle: "Test Window",
  capturedAt: "2026-07-27T03:04:00.000Z",
}, { analyze: false });
assert.equal(enTextResult.record.language, "english");

// English entries go to English vault, not Japanese vault
let enVocab = fs.readFileSync(getVocabFile("english"), "utf8");
let enRecords = fs.readFileSync(getRecordsFile("english"), "utf8");
let enDateHeadingCount = (enVocab.match(/^## 2026-07-27$/gm) || []).length;

assert(enVocab.includes(`<!-- capture:${enWordResult.record.captureId} -->`));
assert(enVocab.includes("- ubiquitous"));
assert(enVocab.includes(`<!-- capture:${enSentenceResult.record.captureId} -->`));
assert(enVocab.includes("- The quick brown fox jumps over the lazy dog."));
assert(enVocab.includes(`<!-- capture:${enSimpleResult.record.captureId} -->`));
assert(enVocab.includes("- Thank you very much"));

// All English entries should have "分析: pending"
const enPendingCount = (enVocab.match(/分析: pending/g) || []).length;
assert(enPendingCount >= 3);

// records.jsonl files should include language field
assert(enRecords.includes("\"language\":\"english\""));
jaRecords = fs.readFileSync(getRecordsFile("japanese"), "utf8");
assert(jaRecords.includes("\"language\":\"japanese\""));

// Each vault has its own date heading
assert.equal(enDateHeadingCount, 1);

// English git should have English commit messages
let enGitLog = execFileSync("git", ["log", "--oneline"], { cwd: getVaultDir("english"), encoding: "utf8" });
assert(enGitLog.includes("Add English capture 2026-07-27 03:02"));

// Japanese entries should NOT be in English vault
assert(!enVocab.includes("これはテストです。"));

// English entries should NOT be in Japanese vault
jaVocab = fs.readFileSync(getVocabFile("japanese"), "utf8");
assert(!jaVocab.includes("ubiquitous"));

// --- Async analysis tests ---

(async () => {
  // Japanese analysis
  await analyzeAndUpdate(result.record, {
    analyzer: async () => ({
      type: "sentence",
      kana: "これは てすとです。",
      chinese: "这是测试。",
      usage: "用于说明某物是测试。",
      breakdown: [
        { surface: "これ", kana: "これ", chinese: "这个", usage: "指示代词" },
        { surface: "は", kana: "は", chinese: "主题助词", usage: "提示主题" },
        { surface: "テスト", kana: "てすと", chinese: "测试", usage: "名词" },
        { surface: "です", kana: "です", chinese: "是", usage: "礼貌判断助动词" },
      ],
    }),
  });

  jaVocab = fs.readFileSync(getVocabFile("japanese"), "utf8");
  jaRecords = fs.readFileSync(getRecordsFile("japanese"), "utf8");
  jaGitLog = execFileSync("git", ["log", "--oneline"], { cwd: getVaultDir("japanese"), encoding: "utf8" });
  jaDateHeadingCount = (jaVocab.match(/^## 2026-07-27$/gm) || []).length;

  assert(jaVocab.includes("  - 假名: これは てすとです。"));
  assert(jaVocab.includes("  - 中文: 这是测试。"));
  assert(jaVocab.includes("  - 类型: 句子"));
  assert(jaVocab.includes("  - 用法: 用于说明某物是测试。"));
  assert(jaVocab.includes("  - 语法拆分:"));
  assert(jaVocab.includes("    - これ / これ: 这个，指示代词"));
  assert(!jaVocab.includes(`<!-- capture:${result.record.captureId} -->\n- これはテストです。\n  - 分析: pending`));
  assert.equal(jaDateHeadingCount, 1);
  assert(jaRecords.includes("\"analysisStatus\":\"completed\""));
  assert(jaGitLog.includes("Analyze Japanese capture 2026-07-27 01:23"));

  // --- English word analysis ---
  await analyzeAndUpdate(enWordResult.record, {
    analyzer: async () => ({
      type: "word",
      pos: "adjective",
      chinese: "无处不在的",
      exampleSentences: [
        { english: "Smartphones have become ubiquitous.", chinese: "智能手机已经无处不在。" },
        { english: "The species is ubiquitous across the continent.", chinese: "该物种遍布整个大陆。" },
      ],
    }),
  });

  enVocab = fs.readFileSync(getVocabFile("english"), "utf8");
  enRecords = fs.readFileSync(getRecordsFile("english"), "utf8");

  assert(enVocab.includes("  - 词性: adjective"));
  assert(enVocab.includes("  - 中文: 无处不在的"));
  assert(enVocab.includes("  - 常用例句:"));
  assert(enVocab.includes("    - Smartphones have become ubiquitous."));
  assert(enVocab.includes("      智能手机已经无处不在。"));
  assert(enVocab.includes("    - The species is ubiquitous across the continent."));
  assert(enVocab.includes("      该物种遍布整个大陆。"));
  const enWordBlock = enVocab.slice(
    enVocab.indexOf(`<!-- capture:${enWordResult.record.captureId} -->`),
    enVocab.indexOf(`<!-- /capture:${enWordResult.record.captureId} -->`)
  );
  assert(!enWordBlock.includes("  - 假名:"));
  assert(!enWordBlock.includes("  - 语法拆分:"));
  assert(!enWordBlock.includes("  - 分析: pending"));
  assert(enRecords.includes("\"analysisStatus\":\"completed\""));

  // --- English complex sentence analysis (with breakdown) ---
  await analyzeAndUpdate(enSentenceResult.record, {
    analyzer: async () => ({
      type: "sentence",
      chinese: "那只敏捷的棕色狐狸跳过了那只懒狗。",
      breakdown: [
        { word: "The", pos: "article", chinese: "定冠词" },
        { word: "quick", pos: "adjective", chinese: "敏捷的" },
        { word: "brown", pos: "adjective", chinese: "棕色的" },
        { word: "fox", pos: "noun", chinese: "狐狸" },
        { word: "jumps", pos: "verb", chinese: "跳" },
        { word: "over", pos: "preposition", chinese: "越过" },
        { word: "lazy", pos: "adjective", chinese: "懒惰的" },
        { word: "dog", pos: "noun", chinese: "狗" },
      ],
    }),
  });

  enVocab = fs.readFileSync(getVocabFile("english"), "utf8");
  enRecords = fs.readFileSync(getRecordsFile("english"), "utf8");
  enGitLog = execFileSync("git", ["log", "--oneline"], { cwd: getVaultDir("english"), encoding: "utf8" });

  assert(enVocab.includes("  - 中文: 那只敏捷的棕色狐狸跳过了那只懒狗。"));
  assert(enVocab.includes("  - 语法分析:"));
  assert(enVocab.includes("    - The / article: 定冠词"));
  assert(enVocab.includes("    - quick / adjective: 敏捷的"));
  assert(enVocab.includes("    - fox / noun: 狐狸"));
  assert(enVocab.includes("    - dog / noun: 狗"));
  const enSentenceBlock = enVocab.slice(
    enVocab.indexOf(`<!-- capture:${enSentenceResult.record.captureId} -->`),
    enVocab.indexOf(`<!-- /capture:${enSentenceResult.record.captureId} -->`)
  );
  assert(!enSentenceBlock.includes("  - 词性:"));
  assert(!enSentenceBlock.includes("  - 常用例句:"));
  assert(!enSentenceBlock.includes("  - 假名:"));
  assert(enGitLog.includes("Analyze English capture 2026-07-27 03:01"));

  // --- English simple sentence analysis (no breakdown) ---
  await analyzeAndUpdate(enSimpleResult.record, {
    analyzer: async () => ({
      type: "sentence",
      chinese: "非常感谢。",
      breakdown: [],
    }),
  });

  enVocab = fs.readFileSync(getVocabFile("english"), "utf8");

  assert(enVocab.includes("  - 中文: 非常感谢。"));
  const enSimpleBlock = enVocab.slice(
    enVocab.indexOf(`<!-- capture:${enSimpleResult.record.captureId} -->`),
    enVocab.indexOf(`<!-- /capture:${enSimpleResult.record.captureId} -->`)
  );
  assert(!enSimpleBlock.includes("语法分析:"));
  assert(!enSimpleBlock.includes("  - 词性:"));
  assert(!enSimpleBlock.includes("  - 假名:"));

  // --- Verify vault separation ---
  // Japanese vault should still only have Japanese entries
  jaVocab = fs.readFileSync(getVocabFile("japanese"), "utf8");
  assert(jaVocab.includes("  - 假名: これは てすとです。"));
  assert(jaVocab.includes("  - 中文: 这是测试。"));
  assert(jaVocab.includes("    - これ / これ: 这个，指示代词"));
  assert(!jaVocab.includes("ubiquitous"));
  assert(!jaVocab.includes("The quick brown fox"));

  // English vault should not have Japanese
  enVocab = fs.readFileSync(getVocabFile("english"), "utf8");
  assert(!enVocab.includes("これはテストです"));

  // --- Japanese dedup test ---
  const jaDedupResult = saveRecord({
    text: "僕は僕です。",
    appName: "Test App",
    windowTitle: "Test Window",
    capturedAt: "2026-07-27T05:00:00.000Z",
  }, { analyze: false });

  await analyzeAndUpdate(jaDedupResult.record, {
    analyzer: async () => ({
      type: "sentence",
      kana: "ぼくは ぼくです。",
      chinese: "我是我。",
      usage: "用于表达身份。",
      breakdown: [
        { surface: "僕", kana: "ぼく", chinese: "我", usage: "第一人称代词（男性）" },
        { surface: "は", kana: "は", chinese: "主题助词", usage: "提示主题" },
        { surface: "僕", kana: "ぼく", chinese: "我", usage: "第一人称代词（男性）" },
        { surface: "僕", kana: "ぼく", chinese: "我", usage: "名词（仆人）" },
        { surface: "です", kana: "です", chinese: "是", usage: "礼貌判断助动词" },
      ],
    }),
  });

  jaVocab = fs.readFileSync(getVocabFile("japanese"), "utf8");
  const bokuPronounMatches = (jaVocab.match(/僕 \/ ぼく: 我，第一人称代词（男性）/g) || []).length;
  const bokuNounMatches = (jaVocab.match(/僕 \/ ぼく: 我，名词（仆人）/g) || []).length;
  assert.equal(bokuPronounMatches, 1, "duplicate same-usage should be removed (Japanese)");
  assert.equal(bokuNounMatches, 1, "different-usage should be kept (Japanese)");

  // --- English dedup test ---
  const enDedupResult = saveRecord({
    text: "The cat and the dog.",
    appName: "Test App",
    windowTitle: "Test Window",
    capturedAt: "2026-07-27T05:01:00.000Z",
  }, { analyze: false });

  await analyzeAndUpdate(enDedupResult.record, {
    analyzer: async () => ({
      type: "sentence",
      chinese: "猫和狗。",
      breakdown: [
        { word: "The", pos: "article", chinese: "定冠词" },
        { word: "cat", pos: "noun", chinese: "猫" },
        { word: "and", pos: "conjunction", chinese: "和" },
        { word: "The", pos: "article", chinese: "定冠词" },
        { word: "dog", pos: "noun", chinese: "狗" },
      ],
    }),
  });

  enVocab = fs.readFileSync(getVocabFile("english"), "utf8");
  const enDedupBlock = enVocab.slice(
    enVocab.indexOf(`<!-- capture:${enDedupResult.record.captureId} -->`),
    enVocab.indexOf(`<!-- /capture:${enDedupResult.record.captureId} -->`)
  );
  const theMatches = (enDedupBlock.match(/The \/ article/g) || []).length;
  assert.equal(theMatches, 1, "duplicate same-pos should be removed (English)");

  // Verify env vars and module exports
  const { JA_VAULT_DIR, EN_VAULT_DIR } = require("./server");
  assert.equal(JA_VAULT_DIR, jaTempDir);
  assert.equal(EN_VAULT_DIR, enTempDir);
  assert.equal(getVaultDir("japanese"), jaTempDir);
  assert.equal(getVaultDir("english"), enTempDir);
  assert.equal(getVocabFile("japanese"), path.join(jaTempDir, "vocabulary.md"));
  assert.equal(getVocabFile("english"), path.join(enTempDir, "vocabulary.md"));

  for (const text of ["IT", "“US”", "with you", "Who are you?", "take"]) {
    assert.equal(saveRecord({ text }, { analyze: false }).record.text, text);
  }

  console.log(`OK: captured and analyzed test records`);
  console.log(`  Japanese vault: ${jaTempDir}`);
  console.log(`  English vault: ${enTempDir}`);
})().catch((error) => {
  console.error(error);
  process.exit(1);
});
