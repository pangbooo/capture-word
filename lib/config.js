const fs = require("fs");
const os = require("os");
const path = require("path");

(function loadEnvFile() {
  const envPath = path.join(__dirname, "..", ".env");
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
  const expandHome = (p) => p.replace(/^~(?=$|\/)/, os.homedir());
  const applyConfig = (config) => {
    if (config.jaCaptureDir && !process.env.JAPANESE_CAPTURE_DIR) process.env.JAPANESE_CAPTURE_DIR = expandHome(config.jaCaptureDir);
    if (config.enCaptureDir && !process.env.EN_CAPTURE_DIR) process.env.EN_CAPTURE_DIR = expandHome(config.enCaptureDir);
    if (config.hotkey && !process.env.JAPANESE_CAPTURE_HOTKEY) process.env.JAPANESE_CAPTURE_HOTKEY = config.hotkey;
  };

  const localConfigPath = path.join(__dirname, "..", "config.local.json");
  if (fs.existsSync(localConfigPath)) {
    try { applyConfig(JSON.parse(fs.readFileSync(localConfigPath, "utf8"))); } catch (_) {}
  }

  const userConfigPath = path.join(os.homedir(), ".japanese-capture", "config.json");
  if (fs.existsSync(userConfigPath)) {
    try { applyConfig(JSON.parse(fs.readFileSync(userConfigPath, "utf8"))); } catch (_) {}
  }
})();

const HOST = process.env.JAPANESE_CAPTURE_HOST || "127.0.0.1";
const PORT = Number(process.env.JAPANESE_CAPTURE_PORT || 47321);
const JA_VAULT_DIR =
  process.env.JAPANESE_CAPTURE_DIR ||
  path.join(os.homedir(), "Documents", "CaptureWord", "ja");
const EN_VAULT_DIR =
  process.env.EN_CAPTURE_DIR ||
  path.join(os.homedir(), "Documents", "CaptureWord", "en");
const HOTKEY = process.env.JAPANESE_CAPTURE_HOTKEY || "opt+W";
const CONFIG_FILE = path.join(__dirname, "..", "config.local.json");
const USER_CONFIG_DIR = path.join(os.homedir(), ".japanese-capture");
const USER_CONFIG_FILE = path.join(USER_CONFIG_DIR, "config.json");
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

module.exports = {
  HOST,
  PORT,
  JA_VAULT_DIR,
  EN_VAULT_DIR,
  HOTKEY,
  CONFIG_FILE,
  DEFAULT_DEEPSEEK_MODEL,
  getVaultDir,
  getVocabFile,
  getRecordsFile,
  getLogFile,
};
