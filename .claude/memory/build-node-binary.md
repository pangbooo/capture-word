---
name: build-node-binary
description: build.sh 必须每次都重新编译 Node binary，不能跳过
metadata:
  type: feedback
---

`app/build.sh` 中 Node binary 的 pkg 编译必须每次都执行，不能因为 `dist/japanese-capture-server` 已存在就跳过。

**Why:** 之前 `build.sh` 里有 `if [ ! -f "$NODE_BINARY" ]` 判断，binary 存在就跳过 pkg。当只改了 `lib/analysis.js` 等 JS 文件时，build 不会重新编译 Node binary，导致 `.app` 里打包的仍是旧版本代码。测试通过但实际运行不生效，因为测试直接用 Node 运行源码，而 app 用的是 pkg 打包的二进制。

**How to apply:** 修改 `lib/*.js` 或 `server.js` 后，build 前确保 Node binary 会被重新编译。已在 `build.sh` 中去掉了跳过逻辑。
