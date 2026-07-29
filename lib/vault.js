const fs = require("fs");
const path = require("path");
const { execFileSync } = require("child_process");
const { getVaultDir, getLogFile } = require("./config");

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

function shortGitError(error) {
  const text = [error.stderr, error.stdout, error.message].filter(Boolean).join("\n").trim();
  return text.split("\n").filter(Boolean).slice(-3).join(" ");
}

module.exports = {
  ensureVault,
  ensureGitIdentity,
  appendLog,
  runGit,
  gitRemoteExists,
  commitVault,
  shortGitError,
};
