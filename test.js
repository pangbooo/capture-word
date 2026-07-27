const assert = require("assert");
const fs = require("fs");
const os = require("os");
const path = require("path");
const { execFileSync } = require("child_process");

const tempDir = fs.mkdtempSync(path.join(os.tmpdir(), "japanese-capture-test-"));
process.env.JAPANESE_CAPTURE_DIR = tempDir;

const { analyzeAndUpdate, saveRecord } = require("./server");

const result = saveRecord({
  text: "これはテストです。",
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

let vocabulary = fs.readFileSync(path.join(tempDir, "vocabulary.md"), "utf8");
let records = fs.readFileSync(path.join(tempDir, "records.jsonl"), "utf8");
const gitDirExists = fs.existsSync(path.join(tempDir, ".git"));
let gitLog = execFileSync("git", ["log", "--oneline"], { cwd: tempDir, encoding: "utf8" });
let dateHeadingCount = (vocabulary.match(/^## 2026-07-27$/gm) || []).length;

assert(vocabulary.includes("## 2026-07-27"));
assert(vocabulary.includes(`<!-- capture:${result.record.captureId} -->`));
assert(vocabulary.includes("- これはテストです。"));
assert(vocabulary.includes("- 二つ目のテストです。"));
assert(vocabulary.includes("  - 分析: pending"));
assert(vocabulary.includes("  - App: Test App"));
assert(records.includes("\"text\":\"これはテストです。\""));
assert(records.includes("\"text\":\"二つ目のテストです。\""));
assert.equal(dateHeadingCount, 1);
assert(gitDirExists);
assert(gitLog.includes("Add Japanese capture 2026-07-27 02:23"));

(async () => {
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

  vocabulary = fs.readFileSync(path.join(tempDir, "vocabulary.md"), "utf8");
  records = fs.readFileSync(path.join(tempDir, "records.jsonl"), "utf8");
  gitLog = execFileSync("git", ["log", "--oneline"], { cwd: tempDir, encoding: "utf8" });
  dateHeadingCount = (vocabulary.match(/^## 2026-07-27$/gm) || []).length;

  assert(vocabulary.includes("  - 假名: これは てすとです。"));
  assert(vocabulary.includes("  - 中文: 这是测试。"));
  assert(vocabulary.includes("  - 类型: 句子"));
  assert(vocabulary.includes("  - 用法: 用于说明某物是测试。"));
  assert(vocabulary.includes("  - 语法拆分:"));
  assert(vocabulary.includes("    - これ / これ: 这个，指示代词"));
  assert(!vocabulary.includes(`<!-- capture:${result.record.captureId} -->\n- これはテストです。\n  - 分析: pending`));
  assert.equal(dateHeadingCount, 1);
  assert(records.includes("\"analysisStatus\":\"completed\""));
  assert(gitLog.includes("Analyze Japanese capture 2026-07-27 01:23"));

  console.log(`OK: captured and analyzed test records in ${tempDir}`);
})().catch((error) => {
  console.error(error);
  process.exit(1);
});
