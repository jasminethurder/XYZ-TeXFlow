<sub>[← 返回 XYZ 全家桶](https://github.com/jasminethurder/XYZ-Suite)</sub>

# XYZ TeXFlow

XYZ TeXFlow 是一个 macOS 原生的 LaTeX 编辑器，属于 [XYZ 系列](https://github.com/jasminethurder/XYZ-Suite)。左边写源码，右边看 PDF，保存后自动编译。编译出错时，它会用中文说明哪里错了、该怎么改。它还内置 Codex 对话：Codex 提出的每一处修改都由你逐条确认，确认后才会写进文件。

## 主要功能

- **写作**：LaTeX 语法高亮和自动补全，补全范围包括命令、环境、`\ref`、`\cite`（读取 .bib）和文件路径。另有中英文分开的字数统计。
- **配色主题**：11 套编辑器主题，每套都有浅色和深色两版：默认（Xcode 风格）、GitHub、Solarized、Nord、Catppuccin、Tokyo Night、Gruvbox、Rosé Pine、One，以及 XYZ 原创的“宣纸 · 墨夜”和“青瓷”。在“设置 › 编辑器”里看着预览选，或者用菜单“显示 › 编辑器主题”切换。界面可以跟随系统，也可以固定为浅色或深色。
- **编译**：用你电脑上的 TeX Live（`latexmk`）编译，结果和命令行一致。程序会自动判断用 pdfLaTeX、XeLaTeX 还是 LuaLaTeX，也支持多文件项目。辅助文件放在项目里隐藏的 `.texflow` 文件夹中。
- **中文错误提示**：常见错误都附有中文解释和修改建议，出错行会标红，按 ⌘' 依次跳到每个问题。
- **PDF 预览**：重新编译后停在原来的阅读位置。支持 SyncTeX 双向跳转：⇧⌘J 从源码跳到 PDF，在 PDF 上 ⌘+点击跳回源码。
- **Codex 对话**（⌥⌘I）：用中文告诉 Codex 要改什么。它只在项目的副本里改文件，所有改动按处列出，你逐处“接受”或“拒绝”，接受后的修改可以 ⌘Z 撤销。可以切换模型和推理强度，也能看到额度用量。
- **运行环境检测**：一键查出电脑上的 TeX 和 Codex 在哪里，缺什么组件，并给出安装命令。
- **自动更新**：有新版本时点一下“立即更新”，程序会自动下载、验证签名、替换并重新打开。

## 安装

需要 macOS 14 或更高版本，以及 [MacTeX](https://www.tug.org/mactex/)（或包含 `latexmk` 的 TeX Live）。Apple 芯片和 Intel 都支持（Intel Mac 未实测）。Codex 对话是可选功能：装了 ChatGPT 桌面版就能直接用，也可以用 `npm i -g @openai/codex` 安装。

### 下载安装

1. 从 [Releases](https://github.com/jasminethurder/XYZ-TeXFlow/releases/latest) 下载 `XYZ-TeXFlow.zip`，解压后把 “XYZ TeXFlow” 拖进“应用程序”文件夹。
2. 第一次打开时，系统会拦下这个应用，因为它没有经过 Apple 公证。打开“系统设置 → 隐私与安全性”，在页面下方点“仍要打开”即可。如果提示“已损坏”，先在终端运行下面的命令，再打开：

   ```bash
   xattr -dr com.apple.quarantine "/Applications/XYZ TeXFlow.app"
   ```

3. 以后有新版本时，程序会自动提示。也可以在菜单“XYZ TeXFlow → 检查更新…”里手动检查。

### 从源码构建

构建需要 Xcode 或 Command Line Tools。

```bash
./scripts/build_app.sh
```

生成的应用是 `build/XYZ TeXFlow.app`。要安装到“应用程序”文件夹，先退出正在运行的 XYZ TeXFlow，再运行：

```bash
rm -rf "/Applications/XYZ TeXFlow.app" && ditto "build/XYZ TeXFlow.app" "/Applications/XYZ TeXFlow.app"
```

运行单元测试：

```bash
swift test
```

## 基本用法

1. 打开后在欢迎窗口选“新建项目…”，挑一个模板（中文文档、英文论文、幻灯片、学位论文、空白文档）。已有项目用“打开文件或文件夹…”打开。
2. 按 ⌘S 保存，右侧 PDF 会自动刷新。默认是“保存时编译”，在设置里可以改成“手动”或“停止输入后自动编译”。
3. 编译出错时，看出错行和左侧“问题”列表里的中文说明。
4. 想让 Codex 帮忙时，按 ⌥⌘I 打开对话面板。选中文字再提问，Codex 会只改选中的部分。
5. 找不到 TeX 或 Codex 时，打开“设置 → 通用 → 运行环境”，点“检测 TeX 和 Codex”。

想双击 .tex 文件就用 XYZ TeXFlow 打开：在访达里选中一个 .tex 文件，按 ⌘I，在“打开方式”里选 XYZ TeXFlow，再点“全部更改…”。

需要时可以在 .tex 文件开头写魔法注释：

```latex
% !TEX program = xelatex     % 指定引擎：pdflatex / xelatex / lualatex
% !TEX root = ../main.tex    % 子文件指向主文件，在子文件里也能直接编译
```

### 常用快捷键

| 操作 | 快捷键 |
| --- | --- |
| 编译 / 停止编译 | ⌘R / ⌘. |
| 在 PDF 中定位 / PDF 跳回源码 | ⇧⌘J / 在 PDF 上 ⌘+点击 |
| 下一个问题 | ⌘' |
| 快速打开文件 / 在项目中搜索 | ⇧⌘O / ⇧⌘F |
| 显示或隐藏 Codex 对话 | ⌥⌘I |
| 显示或隐藏编译日志 | ⇧⌘Y |
| 清理辅助文件 | ⇧⌘K |

## 发布新版本（维护者）

更新包用 Ed25519 签名。已安装的 XYZ TeXFlow 只接受这把密钥签过的版本。

```bash
./scripts/release.sh --setup-key   # 只需一次：生成签名密钥，存进“钥匙串”，公钥写进 Info.plist
./scripts/release.sh 1.2           # 发布 1.2：跑测试、改版本号、打包（Apple 芯片 + Intel 通用版）、签名、发布到 GitHub Releases
```

签名密钥在“钥匙串访问”里，名称是 “TeXFlow Update Signing”，请自行备份。如果密钥丢了，已经安装的版本就收不到后续更新。

## 代码结构

```
Sources/TeXFlowCore/     纯逻辑：日志解析、错误解释、SyncTeX、BibTeX、项目模板、差异计算、版本与签名校验、主题配色等
Sources/TeXFlow/         界面：编辑器、PDF 预览、Codex 面板、设置、运行环境检测、自动更新
Sources/TeXFlowRelease/  发布用的签名小工具（scripts/release.sh 会调用）
Tests/                   TeXFlowCore 的单元测试
scripts/                 build_app.sh（打包 .app）、release.sh（发布新版本）、make_icon.swift（生成图标）
```

## 许可证

[MIT](LICENSE)
