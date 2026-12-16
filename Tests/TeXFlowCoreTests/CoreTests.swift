import XCTest
@testable import TeXFlowCore

final class LexerTests: XCTestCase {
    func kinds(_ text: String) -> [(String, TokenKind)] {
        let u = Array(text.utf16)
        return LaTeXLexer.tokenize(text).map { t in
            (String(decoding: u[t.start..<(t.start + t.length)], as: UTF16.self), t.kind)
        }
    }

    func testBasicTokens() {
        let toks = kinds("Hello \\textbf{x} % note")
        XCTAssertEqual(toks.first?.0, "\\textbf")
        XCTAssertEqual(toks.first?.1, .command)
        XCTAssertEqual(toks.last?.0, "% note")
        XCTAssertEqual(toks.last?.1, .comment)
    }

    func testInlineMath() {
        let toks = kinds("a $x^2$ b")
        XCTAssertTrue(toks.contains { $0.0 == "$" && $0.1 == .mathDelimiter })
        XCTAssertTrue(toks.contains { $0.0 == "x" && $0.1 == .math })
        XCTAssertTrue(toks.contains { $0.0 == "^" && $0.1 == .special })
    }

    func testEscapedPercentIsNotComment() {
        let toks = kinds("50\\% of")
        XCTAssertFalse(toks.contains { $0.1 == .comment })
    }

    func testMathEnvironmentSpansLines() {
        let text = "\\begin{equation}\n  a + b\n\\end{equation}\nafter"
        let toks = kinds(text)
        XCTAssertTrue(toks.contains { $0.0 == "equation" && $0.1 == .environment })
        XCTAssertTrue(toks.contains { $0.0.contains("a + b") && $0.1 == .math })
        XCTAssertFalse(toks.contains { $0.0.contains("after") })
    }

    func testBlankLineResetsMath() {
        let text = "start $x\n\nplain text here"
        let u = Array(text.utf16)
        u.withUnsafeBufferPointer { b in
            let (_, states) = LaTeXLexer.scanDocument(b, language: .latex)
            XCTAssertEqual(states[1], .inlineDollar)
            XCTAssertEqual(states[2], .normal)
        }
    }

    func testVerbatim() {
        let text = "\\begin{verbatim}\n$x % not comment\n\\end{verbatim}\n% real"
        let toks = kinds(text)
        XCTAssertTrue(toks.contains { $0.0 == "$x % not comment" && $0.1 == .verbatim })
        XCTAssertTrue(toks.contains { $0.0 == "% real" && $0.1 == .comment })
    }

    func testSectionAndReference() {
        let toks = kinds("\\section{Intro}\\label{sec:intro} see \\cite[p.~2]{knuth}")
        XCTAssertTrue(toks.contains { $0.0 == "Intro" && $0.1 == .sectionTitle })
        XCTAssertTrue(toks.contains { $0.0 == "sec:intro" && $0.1 == .reference })
        XCTAssertTrue(toks.contains { $0.0 == "knuth" && $0.1 == .reference })
    }

    func testVerbCommand() {
        let toks = kinds("x \\verb|a%b| y")
        XCTAssertTrue(toks.contains { $0.0 == "|a%b|" && $0.1 == .verbatim })
        XCTAssertFalse(toks.contains { $0.1 == .comment })
    }

    func testDisplayBracket() {
        let text = "\\[\n x \n\\]\ny"
        let u = Array(text.utf16)
        u.withUnsafeBufferPointer { b in
            let (_, states) = LaTeXLexer.scanDocument(b, language: .latex)
            XCTAssertEqual(states[1], .displayBracket)
            XCTAssertEqual(states[3], .normal)
        }
    }
}

final class LogParserTests: XCTestCase {
    func loadSample() throws -> String {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("sample1.log.txt")
        let data = try Data(contentsOf: url)
        return String(decoding: data, as: UTF8.self)
    }

    func testSampleLog() throws {
        let issues = LaTeXLogParser.parse(try loadSample())
        let errors = issues.filter { $0.severity == .error }
        XCTAssertTrue(errors.contains { $0.message == "Undefined control sequence." && $0.line == 7 && $0.file == "./main.tex" })
        XCTAssertTrue(errors.contains { $0.message == "Missing $ inserted." && $0.line == 8 })
        let warnings = issues.filter { $0.severity == .warning }
        XCTAssertTrue(warnings.contains { $0.message.contains("sec:missing") && $0.line == 6 && $0.file == "./main.tex" })
        XCTAssertTrue(warnings.contains { $0.message.contains("nokey") })
        XCTAssertTrue(warnings.contains { $0.message.contains("Token not allowed") && $0.message.contains("math shift") })
        let boxes = issues.filter { $0.severity == .badBox }
        // 第一个坏盒子在 sec/part.tex 第 2 行
        XCTAssertTrue(boxes.contains { $0.file == "./sec/part.tex" && $0.line == 2 })
        // 文件栈恢复：段落中的坏盒子属于 main.tex
        XCTAssertTrue(boxes.contains { $0.file == "./main.tex" && $0.line == 6 })
    }

    func testBibLog() {
        let blg = """
        Warning--I didn't find a database entry for "smith2020"
        I was expecting a `,' or a `}'---line 12 of file refs.bib
        """
        let issues = BibLogParser.parse(blg)
        XCTAssertEqual(issues.count, 2)
        XCTAssertEqual(issues[1].line, 12)
        XCTAssertEqual(issues[1].file, "refs.bib")
    }
}

final class MagicAndEngineTests: XCTestCase {
    func testMagic() {
        let m = MagicComments.parse("% !TEX program = xelatex\n%!TeX root = ../main.tex\n\\documentclass{article}")
        XCTAssertEqual(m.engine, .xelatex)
        XCTAssertEqual(m.root, "../main.tex")
        let ts = MagicComments.parse("% !TeX TS-program = lualatex\n")
        XCTAssertEqual(ts.engine, .lualatex)
    }

    func testEngineDetection() {
        XCTAssertEqual(EngineDetector.detect(in: "\\documentclass{ctexart}\n\\begin{document}x\\end{document}"), .xelatex)
        XCTAssertEqual(EngineDetector.detect(in: "\\documentclass{article}\n\\usepackage{amsmath,fontspec}\n\\begin{document}"), .xelatex)
        XCTAssertEqual(EngineDetector.detect(in: "\\documentclass{article}\n\\usepackage{luatexja}\n\\begin{document}"), .lualatex)
        XCTAssertNil(EngineDetector.detect(in: "\\documentclass{article}\n\\begin{document}hello\\end{document}"))
        XCTAssertEqual(EngineDetector.detect(in: "\\documentclass{article}\n\\begin{document}你好\\end{document}"), .xelatex)
        XCTAssertNil(EngineDetector.detect(in: "\\documentclass{article}\n\\usepackage{CJKutf8}\n\\begin{document}你好\\end{document}"))
        // 注释掉的宏包不算
        XCTAssertNil(EngineDetector.detect(in: "\\documentclass{article}\n%\\usepackage{fontspec}\n\\begin{document}"))
    }
}

final class SyncTeXTests: XCTestCase {
    func testParseView() {
        let out = """
        This is SyncTeX command line utility, version 1.5
        SyncTeX result begin
        Output:/tmp/main.pdf
        Page:2
        x:160.335449
        y:156.585541
        h:133.768356
        v:158.522720
        W:360.122620
        H:8.855677
        before:
        offset:-1
        middle:
        after:
        SyncTeX result end
        """
        let boxes = SyncTeXOutputParser.parseView(out)
        XCTAssertEqual(boxes.count, 1)
        XCTAssertEqual(boxes[0].page, 2)
        XCTAssertEqual(boxes[0].h, 133.768356, accuracy: 1e-6)
        XCTAssertEqual(boxes[0].height, 8.855677, accuracy: 1e-6)
    }

    func testParseEdit() {
        let out = "SyncTeX result begin\nOutput:/a.pdf\nInput:/x/./chapters/ch1.tex\nLine:2\nColumn:-1\nOffset:0\nSyncTeX result end"
        let loc = SyncTeXOutputParser.parseEdit(out)
        XCTAssertEqual(loc?.file, "/x/./chapters/ch1.tex")
        XCTAssertEqual(loc?.line, 2)
    }
}

final class BibAndIndexTests: XCTestCase {
    func testBib() {
        let bib = """
        @article{smith2020,
          title = {Deep {L}earning for \\LaTeX},
          author = "Smith, John and Doe, Jane",
          year = 2020,
          journal = {Nature}
        }
        @string{foo = "bar"}
        @book{knuth, title={The \\TeX book}, author={Donald Knuth}, year={1984}}
        """
        let entries = BibParser.parse(bib)
        XCTAssertEqual(entries.map(\.key), ["smith2020", "knuth"])
        XCTAssertEqual(entries[0].title, "Deep Learning for")
        XCTAssertEqual(entries[0].year, "2020")
        XCTAssertEqual(entries[0].shortAuthor, "Smith 等")
        XCTAssertEqual(entries[1].shortAuthor, "Knuth")
        XCTAssertEqual(entries[1].line, 8)
    }

    func testIndexer() {
        let tex = """
        \\documentclass{article}
        \\newcommand{\\R}{\\mathbb{R}}
        \\newcommand\\norm[1]{\\lVert #1 \\rVert}
        \\DeclareMathOperator{\\Tr}{Tr}
        \\begin{document}
        \\section{Intro \\label{sec:a}}
        \\subsection*{Details}
        \\begin{equation}
          x = 1 \\label{eq:x}
        \\end{equation}
        \\begin{figure}
          \\caption{A nice figure}
        \\end{figure}
        \\input{chapters/one}
        \\include{two}
        \\bibliography{refs,more}
        % \\section{Commented}
        \\end{document}
        """
        let idx = DocumentIndexer.index(tex)
        XCTAssertTrue(idx.hasDocumentClass)
        XCTAssertEqual(idx.outline.map(\.title), ["Intro", "Details", "A nice figure"])
        XCTAssertEqual(idx.outline.map(\.kind), [.section, .subsection, .figure])
        XCTAssertEqual(idx.labels.map(\.name), ["sec:a", "eq:x"])
        XCTAssertEqual(idx.labels[1].environment, "equation")
        XCTAssertEqual(idx.includes.map(\.path), ["chapters/one", "two"])
        XCTAssertEqual(idx.bibResources, ["refs.bib", "more.bib"])
        XCTAssertEqual(idx.commands.map(\.name), ["R", "norm", "Tr"])
        XCTAssertEqual(idx.commands[1].argCount, 1)
    }

    func testFuzzy() {
        XCTAssertNotNil(FuzzyMatcher.score("textbf", query: "tbf"))
        XCTAssertNil(FuzzyMatcher.score("alpha", query: "xyz"))
        XCTAssertGreaterThan(FuzzyMatcher.score("frac", query: "fr")!, FuzzyMatcher.score("dfrac", query: "fr")!)
    }

    func testWordCount() {
        let tex = "\\documentclass{article}\n\\begin{document}\n\\section{引言}\nHello world, 你好世界。$x+y$ and \\textbf{bold}.\n% comment words\n\\end{document}"
        let wc = WordCounter.count(tex)
        XCTAssertEqual(wc.cjkCharacters, 6)
        XCTAssertEqual(wc.words, 4) // Hello world and bold
        XCTAssertEqual(wc.inlineMath, 1)
    }
}

final class CTeXLogTests: XCTestCase {
    /// 真实的 ctex + XeLaTeX 日志：fontspec 的 Info 等提示不应被当成问题
    func testCTeXLogHasNoSpuriousIssues() throws {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("ctex-sample.log.txt")
        let text = try String(contentsOf: url, encoding: .utf8)
        let issues = LaTeXLogParser.parse(text).filter { $0.severity <= .warning }
        XCTAssertTrue(issues.isEmpty, "\(issues)")
    }
}

final class PackageErrorTests: XCTestCase {
    func testPackageErrorJoinsContinuationLines() {
        let log = """
        ./main.tex:3: Package fontspec Error: 
        (fontspec)                The font "Foo" cannot be found; this may
        (fontspec)                be but usually is not a fontspec bug.

        For immediate help type H <return>.
         ...                                              
        l.3 \\setmainfont{Foo}

        """
        let issues = LaTeXLogParser.parse(log)
        XCTAssertEqual(issues.count, 1)
        XCTAssertEqual(issues.first?.message, "Package fontspec Error: The font \"Foo\" cannot be found; this may be but usually is not a fontspec bug.")
        XCTAssertEqual(issues.first?.line, 3)
        XCTAssertEqual(LaTeXErrorExplainer.explain(message: issues[0].message, detail: nil), "找不到字体：检查字体名称是否正确、是否已安装")
    }

    func testNoPagesOfOutputIsAnError() {
        let issues = LaTeXLogParser.parse("(./main.tex\nNo pages of output.\nTranscript written on main.log.\n")
        XCTAssertEqual(issues.map(\.severity), [.error])
        XCTAssertNotNil(LaTeXErrorExplainer.explain(message: issues[0].message, detail: nil))
    }
}

final class SpellingSuggestionTests: XCTestCase {
    func testSuggestsClosestCommand() {
        let known = ["textbf", "textit", "section", "subsection", "includegraphics", "frac", "alpha"]
        let detail = "l.6 在这里开始写作。\\textbff\n                    {粗体}"
        XCTAssertEqual(LaTeXErrorExplainer.explain(message: "Undefined control sequence.", detail: detail, knownCommands: known),
                       "未定义的命令 \\textbff：你是不是想写 \\textbf？")
        XCTAssertEqual(LaTeXErrorExplainer.suggestion(for: "sectoin", among: known), "section")        // 相邻交换
        XCTAssertEqual(LaTeXErrorExplainer.suggestion(for: "includegraphic", among: known), "includegraphics")
        XCTAssertNil(LaTeXErrorExplainer.suggestion(for: "foobar", among: known))
        XCTAssertNil(LaTeXErrorExplainer.suggestion(for: "textbf", among: known))                    // 自身不算
    }

    func testMissingPackageHint() {
        XCTAssertEqual(LaTeXErrorExplainer.explain(message: "Undefined control sequence.", detail: "l.9 \\includegraphics", knownCommands: ["includegraphics"]),
                       "未定义的命令 \\includegraphics：需要在导言区加上 \\usepackage{graphicx}")
    }
}

final class ErrorExplainerTests: XCTestCase {
    func testUndefinedControlSequenceNamesTheCommand() {
        let e = LaTeXErrorExplainer.explain(message: "Undefined control sequence.",
                                            detail: "l.30 见表~\\ref{tab:results}，中文测试。 \\undefinedmacro\n{x}")
        XCTAssertEqual(e, "未定义的命令 \\undefinedmacro：检查拼写，或是否忘了加载相应的宏包")
    }

    func testCommonMessages() {
        XCTAssertEqual(LaTeXErrorExplainer.explain(message: "Citation `knuth' on page 1 undefined", detail: nil),
                       "找不到文献 knuth：检查 .bib 文件里有没有这个条目")
        XCTAssertEqual(LaTeXErrorExplainer.explain(message: "Reference `fig:a' on page 2 undefined", detail: nil),
                       "找不到标签 fig:a：检查对应的 \\label 是否存在")
        XCTAssertEqual(LaTeXErrorExplainer.explain(message: "LaTeX Error: File `foo.sty' not found.", detail: nil),
                       "找不到 foo.sty：宏包未安装，或名字写错了")
        XCTAssertEqual(LaTeXErrorExplainer.explain(message: "LaTeX Error: \\begin{itemize} on input line 12 ended by \\end{enumerate}.", detail: nil),
                       "环境不配对：第 12 行的 \\begin{itemize} 被 \\end{enumerate} 结束了")
        XCTAssertEqual(LaTeXErrorExplainer.explain(message: "Missing $ inserted.", detail: nil),
                       "缺少 $：^、_、\\alpha 等数学符号只能写在公式里")
        XCTAssertNil(LaTeXErrorExplainer.explain(message: "Something unusual happened", detail: nil))
    }
}

/// 集成测试：每个新建项目模板都必须能用本机 TeX Live 直接编译通过（没有 latexmk 时跳过）。
final class TemplateCompileTests: XCTestCase {
    func testAllTemplatesCompile() throws {
        let latexmk = ["/Library/TeX/texbin/latexmk", "/usr/local/texlive/2026/bin/universal-darwin/latexmk"]
            .first { FileManager.default.isExecutableFile(atPath: $0) }
        guard let latexmk else { throw XCTSkip("没有找到 latexmk") }
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("texflow-templates-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: base) }
        for t in ProjectTemplates.all {
            let root = try ProjectTemplates.create(t, name: t.id, in: base)
            let main = root.appendingPathComponent(t.mainFile)
            let text = try String(contentsOf: main, encoding: .utf8)
            let engine = MagicComments.parse(text).engine ?? EngineDetector.detect(in: text) ?? .pdflatex
            let p = Process()
            p.executableURL = URL(fileURLWithPath: latexmk)
            p.arguments = [engine.latexmkFlag, "-interaction=nonstopmode", "-halt-on-error", "-outdir=.texflow", t.mainFile]
            p.currentDirectoryURL = root
            var env = ProcessInfo.processInfo.environment
            env["PATH"] = "/Library/TeX/texbin:" + (env["PATH"] ?? "/usr/bin:/bin")
            p.environment = env
            p.standardOutput = FileHandle.nullDevice
            p.standardError = FileHandle.nullDevice
            try p.run()
            p.waitUntilExit()
            let pdf = root.appendingPathComponent(".texflow").appendingPathComponent((t.mainFile as NSString).deletingPathExtension + ".pdf")
            XCTAssertEqual(p.terminationStatus, 0, "模板「\(t.title)」编译失败")
            XCTAssertTrue(FileManager.default.fileExists(atPath: pdf.path), "模板「\(t.title)」没有生成 PDF")
            // 不应有未解决的引用或文献
            let log = (try? String(contentsOf: pdf.deletingPathExtension().appendingPathExtension("log"), encoding: .utf8)) ?? ""
            let problems = LaTeXLogParser.parse(log).filter { $0.severity <= .warning }
            var context = ""
            if let r = log.range(of: "Error") {
                context = String(log[r.lowerBound...].prefix(700))
            }
            XCTAssertTrue(problems.isEmpty, "模板「\(t.title)」有问题：\(problems.map(\.message))\n\(context)")
        }
    }
}

// MARK: - Codex 改动审阅

final class TextDiffTests: XCTestCase {
    func testHunksAreMinimalBlocks() {
        let old = "a\nb\nc\nd\ne\nf\n"
        let new = "a\nB\nc\nd\ne\nf\ng\n"
        let hunks = LineDiff.hunks(old: old, new: new)
        XCTAssertEqual(hunks.count, 2)
        XCTAssertEqual(hunks[0], DiffHunk(oldStart: 1, oldLines: ["b"], newStart: 1, newLines: ["B"]))
        XCTAssertEqual(hunks[1].oldLines, [])
        XCTAssertEqual(hunks[1].newLines, ["g"])
    }

    func testApplyingAllHunksReproducesNewText() {
        var rng = SystemRandomNumberGenerator()
        let words = ["\\section{引言}", "", "正文一。", "正文二。", "\\begin{equation}", "x=1", "\\end{equation}", "结论。"]
        for _ in 0..<300 {
            let a = (0..<Int.random(in: 0...12, using: &rng)).map { _ in words.randomElement(using: &rng)! }
            let b = (0..<Int.random(in: 0...12, using: &rng)).map { _ in words.randomElement(using: &rng)! }
            let hunks = LineDiff.hunks(old: a, new: b)
            XCTAssertEqual(LineDiff.apply(hunks, to: a), b, "\(a) -> \(b)")
            // 只接受一部分：结果仍然是合法的组合，且不接受时保持原样
            XCTAssertEqual(LineDiff.apply([], to: a), a)
        }
    }

    func testTextPatchMatchesLineReplacement() {
        let texts = ["", "a", "a\n", "a\nb", "a\nb\n", "第一行\n第二行\n\n第四行\n"]
        for text in texts {
            let lines = LineDiff.lines(text)
            for a in 0...lines.count {
                for b in a...lines.count {
                    for newLines in [[], ["X"], ["X", "Y"], [""]] {
                        let (range, s) = TextPatch.replacement(in: text, lines: a..<b, with: newLines)
                        let result = (text as NSString).replacingCharacters(in: range, with: s)
                        var expected = lines
                        expected.replaceSubrange(a..<b, with: newLines)
                        // 末尾插入到不存在的行时，结果以一个额外的换行连接
                        if a == lines.count && newLines.isEmpty { continue }
                        XCTAssertEqual(result, expected.joined(separator: "\n"), "text=\(text.debugDescription) \(a)..<\(b) new=\(newLines)")
                    }
                }
            }
        }
    }

    func testLocateFollowsShiftedText() {
        let base = ["\\section{A}", "旧句子。", "", "\\section{B}", "内容。", ""]
        let hunk = DiffHunk(oldStart: 1, oldLines: ["旧句子。"], newStart: 1, newLines: ["新句子。"])
        // 用户在前面插了两行
        let current = ["% 注释", "% 注释2", "\\section{A}", "旧句子。", "", "\\section{B}", "内容。", ""]
        XCTAssertEqual(HunkLocator.locate(hunk, base: base, in: current, expectedStart: 1), 3..<4)
        // 原文已经被用户改掉：冲突
        let edited = ["\\section{A}", "用户自己改的。", "", "\\section{B}", "内容。", ""]
        XCTAssertNil(HunkLocator.locate(hunk, base: base, in: edited, expectedStart: 1))
        // 纯插入：以上一行为锚点
        let insert = DiffHunk(oldStart: 4, oldLines: [], newStart: 4, newLines: ["新增。"])
        XCTAssertEqual(HunkLocator.locate(insert, base: base, in: current, expectedStart: 4), 6..<6)
    }

    func testInlineChangesHighlightChangedWords() {
        let old = "我们提出了一种新方法，在 \\textbf{三个} 数据集上取得最好结果。"
        let new = "我们提出了一种高效的新方法，在 \\textbf{四个} 数据集上取得最好结果。"
        let c = InlineDiff.changes(old: old, new: new)
        XCTAssertNotNil(c)
        XCTAssertEqual(c?.old.map { String(old[$0]) }, ["三"])
        XCTAssertEqual(c?.new.map { String(new[$0]) }, ["高效的", "四"])
        // 整行重写时不做行内高亮
        XCTAssertNil(InlineDiff.changes(old: "abc def", new: "完全不同的内容"))
    }
}

final class CodexProtocolTests: XCTestCase {
    func testParsesEvents() {
        XCTAssertEqual(CodexEvent.parse(#"{"type":"thread.started","thread_id":"t-1"}"#), .threadStarted(id: "t-1"))
        guard case .itemCompleted(let item)? = CodexEvent.parse(#"{"type":"item.completed","item":{"id":"item_1","type":"command_execution","command":"/bin/zsh -lc 'cat main.tex'","aggregated_output":"x","exit_code":0,"status":"completed"}}"#) else {
            return XCTFail("item")
        }
        XCTAssertEqual(item.kind, .commandExecution)
        XCTAssertEqual(item.displayCommand, "cat main.tex")
        XCTAssertFalse(item.isFailed)
        guard case .itemStarted(let fc)? = CodexEvent.parse(#"{"type":"item.started","item":{"id":"item_2","type":"file_change","changes":[{"path":"/x/main.tex","kind":"update"}],"status":"in_progress"}}"#) else {
            return XCTFail("file change")
        }
        XCTAssertEqual(fc.changes, [.init(path: "/x/main.tex", kind: "update")])
        XCTAssertEqual(CodexEvent.parse(#"{"type":"turn.completed","usage":{"input_tokens":10,"output_tokens":2}}"#), .turnCompleted(inputTokens: 10, outputTokens: 2))
        XCTAssertNil(CodexEvent.parse("Reading additional input from stdin..."))
    }
}

final class ShadowWorkspaceTests: XCTestCase {
    func testSyncAndDetectChanges() throws {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("shadow-\(UUID().uuidString)")
        let project = tmp.appendingPathComponent("project"), shadow = tmp.appendingPathComponent("shadow")
        defer { try? FileManager.default.removeItem(at: tmp) }
        let fm = FileManager.default
        try fm.createDirectory(at: project.appendingPathComponent("chapters"), withIntermediateDirectories: true)
        try fm.createDirectory(at: project.appendingPathComponent(".texflow"), withIntermediateDirectories: true)
        try "\\documentclass{article}\n正文\n".write(to: project.appendingPathComponent("main.tex"), atomically: true, encoding: .utf8)
        try "旧章节\n".write(to: project.appendingPathComponent("chapters/a.tex"), atomically: true, encoding: .utf8)
        try Data([0, 1, 2]).write(to: project.appendingPathComponent("fig.png"))
        try "aux".write(to: project.appendingPathComponent("main.aux"), atomically: true, encoding: .utf8)
        try "x".write(to: project.appendingPathComponent(".texflow/main.log"), atomically: true, encoding: .utf8)

        let ws = ShadowWorkspace(projectRoot: project, shadowRoot: shadow)
        // 编辑器里未保存的内容优先
        let r = try ws.sync(overrides: ["main.tex": "\\documentclass{article}\n未保存的正文\n"])
        XCTAssertEqual(Set(r.base.keys), ["main.tex", "chapters/a.tex"])
        XCTAssertEqual(r.base["main.tex"], "\\documentclass{article}\n未保存的正文\n")
        XCTAssertTrue(fm.fileExists(atPath: shadow.appendingPathComponent("fig.png").path))
        XCTAssertFalse(fm.fileExists(atPath: shadow.appendingPathComponent("main.aux").path))
        XCTAssertFalse(fm.fileExists(atPath: shadow.appendingPathComponent(".texflow").path))

        // 模拟 Codex 的修改
        try "\\documentclass{article}\n改过的正文\n".write(to: shadow.appendingPathComponent("main.tex"), atomically: true, encoding: .utf8)
        try fm.removeItem(at: shadow.appendingPathComponent("chapters/a.tex"))
        try "新文件\n".write(to: shadow.appendingPathComponent("chapters/b.tex"), atomically: true, encoding: .utf8)
        try "临时".write(to: shadow.appendingPathComponent("main.log"), atomically: true, encoding: .utf8)
        let changes = ws.changes(since: r.base)
        XCTAssertEqual(changes.map(\.path), ["chapters/a.tex", "chapters/b.tex", "main.tex"])
        XCTAssertEqual(changes.map(\.kind), [.deleted, .added, .modified])

        // Codex 在副本里编译生成的 PDF 不算改动
        try Data([9, 9, 9]).write(to: shadow.appendingPathComponent("main.pdf"))
        XCTAssertFalse(ws.changes(since: r.base).contains { $0.path == "main.pdf" })

        // 下一轮同步：副本恢复成项目的样子，并报告哪些文件被更新
        let r2 = try ws.sync(overrides: [:])
        XCTAssertEqual(r2.updated, ["main.tex"])
        XCTAssertFalse(fm.fileExists(atPath: shadow.appendingPathComponent("chapters/b.tex").path))
        XCTAssertTrue(fm.fileExists(atPath: shadow.appendingPathComponent("chapters/a.tex").path))
        XCTAssertTrue(ws.changes(since: r2.base).isEmpty)
    }
}

final class CodexModelTests: XCTestCase {
    func testParsesVisibleModelsInPriorityOrder() {
        let json = #"""
        {"models":[
          {"slug":"b","display_name":"B","priority":2,"visibility":"list","default_reasoning_level":"medium",
           "supported_reasoning_levels":[{"effort":"low"},{"effort":"medium"}]},
          {"slug":"hidden","display_name":"H","priority":0,"visibility":"hide"},
          {"slug":"a","display_name":"A","description":"fast","priority":1,"visibility":"list"}
        ]}
        """#
        let models = CodexModelCatalog.parseModels(Data(json.utf8))
        XCTAssertEqual(models.map(\.slug), ["a", "b"])
        XCTAssertEqual(models[1].efforts, ["low", "medium"])
        XCTAssertEqual(models[1].defaultEffort, "medium")
        XCTAssertEqual(models[0].description, "fast")
        XCTAssertTrue(CodexModelCatalog.parseModels(Data("not json".utf8)).isEmpty)
    }

    func testParsesConfigDefaultsAndProfiles() {
        let toml = """
        # 注释
        model = "gpt-a"   # 行尾注释
        model_reasoning_effort = 'xhigh'
        approval_policy = "on-request"

        [mcp_servers.x]
        model = "not-this-one"
        """
        XCTAssertEqual(CodexModelCatalog.parseConfig(toml), CodexDefaults(model: "gpt-a", effort: "xhigh"))
        let withProfile = """
        model = "gpt-a"
        profile = "fast"
        [profiles.fast]
        model = "gpt-b"
        model_reasoning_effort = "low"
        """
        XCTAssertEqual(CodexModelCatalog.parseConfig(withProfile), CodexDefaults(model: "gpt-b", effort: "low"))
        XCTAssertEqual(CodexModelCatalog.parseConfig(""), CodexDefaults())
    }

    func testEffortFallsBackWhenModelDoesNotSupportIt() {
        let luna = CodexModelInfo(slug: "luna", displayName: "Luna", efforts: ["low", "medium", "high", "xhigh", "max"])
        XCTAssertEqual(CodexModelCatalog.effectiveEffort("high", for: luna), "high")
        XCTAssertNil(CodexModelCatalog.effectiveEffort("ultra", for: luna))
        XCTAssertNil(CodexModelCatalog.effectiveEffort("", for: luna))
        XCTAssertEqual(CodexModelCatalog.effectiveEffort("ultra", for: nil), "ultra")
        XCTAssertEqual(CodexModelCatalog.effortTitle("xhigh"), "超高")
    }

    func testRecognizesModelSwitchReminder() {
        let msg = "This session was recorded with model `gpt-6-luna` but is resuming with `gpt-6.2-sol`. Consider switching back to `gpt-6-luna` as it may affect Codex performance."
        let sw = CodexNotices.modelSwitch(msg)
        XCTAssertEqual(sw?.from, "gpt-6-luna")
        XCTAssertEqual(sw?.to, "gpt-6.2-sol")
        XCTAssertNil(CodexNotices.modelSwitch("stream disconnected before completion"))
    }

    func testReadsRealCodexCacheIfPresent() throws {
        let home = CodexModelCatalog.home()
        guard FileManager.default.fileExists(atPath: home.appendingPathComponent("models_cache.json").path) else {
            throw XCTSkip("没有安装 Codex")
        }
        let (models, _) = CodexModelCatalog.load(home: home)
        XCTAssertFalse(models.isEmpty)
        XCTAssertTrue(models.allSatisfy { !$0.displayName.isEmpty })
    }
}

final class CodexQuotaTests: XCTestCase {
    let sample = #"{"timestamp":"2026-12-11T19:32:49.152Z","type":"event_msg","payload":{"type":"token_count","info":null,"rate_limits":{"limit_id":"codex","primary":{"used_percent":16.0,"window_minutes":10080,"resets_at":1797501567},"secondary":{"used_percent":40,"window_minutes":300,"resets_in_seconds":600},"credits":{"has_credits":true,"unlimited":false,"balance":"38414.30"},"plan_type":"pro","rate_limit_reached_type":null}}}"#

    func testParsesRateLimits() throws {
        let r = try XCTUnwrap(CodexQuotaReader.parse(line: sample))
        XCTAssertEqual(r.planTitle, "Pro")
        XCTAssertEqual(r.primary?.usedPercent, 16)
        XCTAssertEqual(r.primary?.title, "每周")
        XCTAssertEqual(r.primary?.resetsAt, Date(timeIntervalSince1970: 1797501567))
        XCTAssertEqual(r.secondary?.title, "每 5 小时")
        XCTAssertEqual(r.primary?.shortTitle, "本周")
        XCTAssertEqual(r.secondary?.shortTitle, "5 小时内")
        // resets_in_seconds 按记录时间换算
        XCTAssertEqual(try XCTUnwrap(r.secondary?.resetsAt).timeIntervalSince(try XCTUnwrap(r.observedAt)), 600, accuracy: 0.01)
        XCTAssertEqual(r.mostUsed?.usedPercent, 40)
        XCTAssertEqual(r.creditsBalance ?? 0, 38414.30, accuracy: 0.001)
        XCTAssertTrue(r.hasCredits)
        XCTAssertNil(CodexQuotaReader.parse(line: #"{"type":"event_msg","payload":{"type":"agent_message"}}"#))
    }

    func testFindsNewestAcrossRollouts() throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("codex-quota-\(UUID().uuidString)")
        let day = home.appendingPathComponent("sessions/2026/12/11")
        try FileManager.default.createDirectory(at: day, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: home) }
        let older = sample.replacingOccurrences(of: "19:32:49", with: "10:00:00").replacingOccurrences(of: "16.0", with: "5.0")
        try (older + "\n{\"type\":\"other\"}\n").write(to: day.appendingPathComponent("rollout-a.jsonl"), atomically: true, encoding: .utf8)
        try (sample + "\n").write(to: day.appendingPathComponent("rollout-b.jsonl"), atomically: true, encoding: .utf8)
        try "not json\n".write(to: day.appendingPathComponent("notes.txt"), atomically: true, encoding: .utf8)
        let r = try XCTUnwrap(CodexQuotaReader.latest(home: home))
        XCTAssertEqual(r.primary?.usedPercent, 16)
        XCTAssertNil(CodexQuotaReader.latest(home: home.appendingPathComponent("missing")))
    }
}

final class ToolVersionTests: XCTestCase {
    func testTeXDistribution() {
        XCTAssertEqual(ToolVersion.texDistribution("pdfTeX 3.141592653-2.6-1.40.29 (TeX Live 2026)\nkpathsea version 6.4.2"), "TeX Live 2026")
        XCTAssertEqual(ToolVersion.texDistribution("pdfTeX 3.141592653-2.6-1.40.26 (TeX Live 2024/Homebrew)"), "TeX Live 2024（Homebrew）")
        XCTAssertNil(ToolVersion.texDistribution("pdfTeX 3.14 (preloaded format=pdflatex)"))
        XCTAssertNil(ToolVersion.texDistribution(""))
    }

    func testLatexmkAndCodexVersions() {
        XCTAssertEqual(ToolVersion.latexmkVersion("Latexmk, John Collins, 9 March 2026. Version 4.88"), "4.88")
        XCTAssertEqual(ToolVersion.latexmkVersion("Latexmk, John Collins, 2 Feb 2024. Version 4.83a\n"), "4.83a")
        XCTAssertNil(ToolVersion.latexmkVersion("command not found"))
        XCTAssertEqual(ToolVersion.codexVersion("codex-cli 0.177.4\n"), "0.177.4")
        XCTAssertEqual(ToolVersion.codexVersion("WARNING: something\ncodex-cli 1.2.0-beta.1"), "1.2.0-beta.1")
        XCTAssertNil(ToolVersion.codexVersion("env: node: No such file or directory"))
    }

    func testTlmgrPackagesAndSources() {
        XCTAssertEqual(ToolVersion.tlmgrPackages(forCommands: ["xelatex", "pdflatex", "lualatex", "biber"]), ["xetex", "latex-bin", "biber"])
        XCTAssertEqual(ToolVersion.codexSource(path: "/Applications/ChatGPT.app/Contents/Resources/codex-cli/bin/codex"), "ChatGPT 桌面版自带")
        XCTAssertEqual(ToolVersion.codexSource(path: "/opt/homebrew/bin/codex"), "Homebrew")
        XCTAssertEqual(ToolVersion.codexSource(path: "/Users/a/.nvm/versions/node/v22.1.0/bin/codex"), "npm")
        XCTAssertNil(ToolVersion.codexSource(path: "/somewhere/codex"))
        XCTAssertEqual(ToolVersion.texSource(path: "/Users/a/Library/TinyTeX/bin/universal-darwin"), "TinyTeX")
        XCTAssertEqual(ToolVersion.shellQuoted("/Library/TeX/texbin/tlmgr"), "/Library/TeX/texbin/tlmgr")
        XCTAssertEqual(ToolVersion.shellQuoted("/Users/a/My TeX/tlmgr"), "'/Users/a/My TeX/tlmgr'")
    }
}

final class UpdateSupportTests: XCTestCase {
    func testVersionCompare() {
        XCTAssertTrue(AppVersion.isNewer("1.10", than: "1.9"))
        XCTAssertTrue(AppVersion.isNewer("1.1", than: "1.0"))
        XCTAssertTrue(AppVersion.isNewer("v2", than: "1.9.9"))
        XCTAssertFalse(AppVersion.isNewer("1.0", than: "1"))
        XCTAssertFalse(AppVersion.isNewer("1.0.0", than: "1.0.1"))
        XCTAssertEqual(AppVersion.compare("1.2-beta", "1.2"), .orderedSame)
    }

    func testSignatureRoundTripAndTamper() throws {
        let priv = UpdateSignature.generatePrivateKey()
        let pub = try UpdateSignature.publicKey(fromPrivateKey: priv)
        var data = Data("TeXFlow.zip contents".utf8)
        let sig = try UpdateSignature.sign(data, privateKey: priv)
        XCTAssertTrue(UpdateSignature.isValid(sig, for: data, publicKey: pub))
        data[0] ^= 1
        XCTAssertFalse(UpdateSignature.isValid(sig, for: data, publicKey: pub))
        // 另一把钥匙签的也不行
        let other = try UpdateSignature.publicKey(fromPrivateKey: UpdateSignature.generatePrivateKey())
        XCTAssertFalse(UpdateSignature.isValid(sig, for: Data("TeXFlow.zip contents".utf8), publicKey: other))
        XCTAssertFalse(UpdateSignature.isValid("not base64", for: data, publicKey: pub))
        XCTAssertThrowsError(try UpdateSignature.sign(data, privateKey: "bad"))
    }

    func testManifestRoundTrip() throws {
        let m = UpdateManifest(version: "1.1", build: "2", minimumSystemVersion: "14.0",
                               url: URL(string: "https://github.com/o/r/releases/download/v1.1/TeXFlow.zip")!,
                               size: 123, signature: "c2ln", notes: "- 新增一键更新")
        let decoded = try UpdateManifest.decode(m.encoded())
        XCTAssertEqual(decoded, m)
        let minimal = try UpdateManifest.decode(Data(#"{"version":"1.2","url":"https://x/y.zip","signature":"abc"}"#.utf8))
        XCTAssertEqual(minimal.version, "1.2")
        XCTAssertNil(minimal.notes)
    }
}

final class ReleaseNotesTests: XCTestCase {
    func testPlainText() {
        let md = "## What's Changed\r\n* 新增一键更新 by @someone\n- 修复 PDF 跳回首页\n\n\n<!-- 注释 -->\n**Full Changelog**: https://x/compare/v1.0...v1.1\n\n"
        XCTAssertEqual(ReleaseNotes.plainText(md),
                       "**What's Changed**\n• 新增一键更新 by @someone\n• 修复 PDF 跳回首页\n\n**Full Changelog**: https://x/compare/v1.0...v1.1")
        XCTAssertEqual(ReleaseNotes.plainText("  \n\n"), "")
    }
}
