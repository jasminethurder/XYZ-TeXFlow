import Foundation

/// 新建项目时可选的模板
public struct ProjectTemplate: Identifiable, Hashable, Sendable {
    public let id: String
    public let title: String
    public let subtitle: String
    public let symbol: String
    public let mainFile: String
    public let files: [String: String]
}

public enum ProjectTemplates {
    public static let all: [ProjectTemplate] = [chinese, article, beamer, thesis, blank]

    static let referencesBib = """
    @book{knuth1984,
      author    = {Donald E. Knuth},
      title     = {The {\\TeX}book},
      publisher = {Addison-Wesley},
      year      = {1984}
    }

    @article{lamport1994,
      author  = {Leslie Lamport},
      title   = {{\\LaTeX}: A Document Preparation System},
      journal = {Addison-Wesley},
      year    = {1994}
    }

    """

    public static let chinese = ProjectTemplate(
        id: "chinese", title: "中文文档", subtitle: "ctexart · XeLaTeX", symbol: "character.textbox.zh",
        mainFile: "main.tex",
        files: [
            "main.tex": """
            % !TEX program = xelatex
            \\documentclass[UTF8,a4paper,12pt]{ctexart}
            \\usepackage{amsmath,amssymb,amsthm}
            \\usepackage{graphicx}
            \\usepackage{booktabs}
            \\usepackage[margin=2.5cm]{geometry}
            \\usepackage[hidelinks]{hyperref}

            \\title{文档标题}
            \\author{作者}
            \\date{\\today}

            \\begin{document}
            \\maketitle

            \\begin{abstract}
              在这里写摘要。
            \\end{abstract}

            \\section{引言}
            \\label{sec:intro}
            在这里开始写作。引用文献的例子~\\cite{knuth1984}。

            \\section{方法}
            \\label{sec:method}
            行内公式 $a^2 + b^2 = c^2$，行间公式：
            \\begin{equation}
              \\int_0^1 x^2 \\,\\mathrm{d}x = \\frac{1}{3}.
              \\label{eq:integral}
            \\end{equation}
            由式~\\eqref{eq:integral} 可知……

            \\begin{table}[htbp]
              \\centering
              \\caption{三线表示例}
              \\label{tab:example}
              \\begin{tabular}{lcc}
                \\toprule
                方法 & 准确率 & 用时 \\\\
                \\midrule
                基线 & 85.2 & 1.0 \\\\
                本文 & \\textbf{91.7} & 1.3 \\\\
                \\bottomrule
              \\end{tabular}
            \\end{table}

            \\section{结论}
            如第~\\ref{sec:intro}~节所述……

            \\bibliographystyle{plain}
            \\bibliography{references}
            \\end{document}

            """,
            "references.bib": referencesBib,
        ])

    public static let article = ProjectTemplate(
        id: "article", title: "英文论文", subtitle: "article · pdfLaTeX", symbol: "doc.text",
        mainFile: "main.tex",
        files: [
            "main.tex": """
            % !TEX program = pdflatex
            \\documentclass[11pt]{article}
            \\usepackage[T1]{fontenc}
            \\usepackage{lmodern}
            \\usepackage{amsmath,amssymb,amsthm}
            \\usepackage{graphicx}
            \\usepackage{booktabs}
            \\usepackage[margin=1in]{geometry}
            \\usepackage[hidelinks]{hyperref}

            \\newtheorem{theorem}{Theorem}

            \\title{Title of the Paper}
            \\author{Your Name}
            \\date{\\today}

            \\begin{document}
            \\maketitle

            \\begin{abstract}
              Write a short summary of your work here.
            \\end{abstract}

            \\section{Introduction}
            \\label{sec:intro}
            Start writing here. Cite related work like this~\\cite{knuth1984}.

            \\section{Method}
            \\label{sec:method}
            An equation with a label:
            \\begin{equation}
              E = mc^2 .
              \\label{eq:energy}
            \\end{equation}
            Equation~\\eqref{eq:energy} is well known.

            \\begin{theorem}
              Every bounded monotone sequence of real numbers converges.
            \\end{theorem}

            \\section{Conclusion}
            As discussed in Section~\\ref{sec:intro}, \\dots

            \\bibliographystyle{plain}
            \\bibliography{references}
            \\end{document}

            """,
            "references.bib": referencesBib,
        ])

    public static let beamer = ProjectTemplate(
        id: "beamer", title: "幻灯片", subtitle: "ctexbeamer · XeLaTeX", symbol: "rectangle.on.rectangle.angled",
        mainFile: "slides.tex",
        files: [
            "slides.tex": """
            % !TEX program = xelatex
            \\documentclass[aspectratio=169]{ctexbeamer}
            \\usetheme{Madrid}
            \\usepackage{amsmath,amssymb}
            \\usepackage{booktabs}

            \\title{报告标题}
            \\subtitle{副标题}
            \\author{报告人}
            \\institute{单位}
            \\date{\\today}

            \\begin{document}

            \\begin{frame}
              \\titlepage
            \\end{frame}

            \\begin{frame}{目录}
              \\tableofcontents
            \\end{frame}

            \\section{研究背景}
            \\begin{frame}{研究背景}
              \\begin{itemize}
                \\item 第一点
                \\item 第二点
                \\item 第三点
              \\end{itemize}
            \\end{frame}

            \\section{方法}
            \\begin{frame}{公式示例}
              对数似然函数：
              \\[
                \\mathcal{L}(\\theta) = \\sum_{i=1}^{n} \\log p(x_i \\mid \\theta)
              \\]
            \\end{frame}

            \\begin{frame}
              \\centering
              \\Huge 谢谢！
            \\end{frame}

            \\end{document}

            """,
        ])

    public static let thesis = ProjectTemplate(
        id: "thesis", title: "学位论文", subtitle: "ctexbook · 多章节", symbol: "books.vertical",
        mainFile: "main.tex",
        files: [
            "main.tex": """
            % !TEX program = xelatex
            \\documentclass[UTF8,a4paper,12pt,openany]{ctexbook}
            \\usepackage{amsmath,amssymb,amsthm}
            \\usepackage{graphicx}
            \\usepackage{booktabs}
            \\usepackage[margin=2.5cm]{geometry}
            \\usepackage[hidelinks]{hyperref}
            \\graphicspath{{figures/}}

            \\title{学位论文题目}
            \\author{作者姓名}
            \\date{\\today}

            \\begin{document}
            \\frontmatter
            \\maketitle
            \\tableofcontents

            \\mainmatter
            \\include{chapters/introduction}
            \\include{chapters/method}
            \\include{chapters/conclusion}

            \\backmatter
            \\bibliographystyle{plain}
            \\bibliography{references}
            \\end{document}

            """,
            "chapters/introduction.tex": """
            % !TEX root = ../main.tex
            \\chapter{绪论}
            \\label{chap:intro}

            \\section{研究背景}
            在这里介绍研究背景~\\cite{knuth1984}。

            \\section{本文结构}
            第~\\ref{chap:method}~章介绍方法，第~\\ref{chap:conclusion}~章总结全文。

            """,
            "chapters/method.tex": """
            % !TEX root = ../main.tex
            \\chapter{研究方法}
            \\label{chap:method}

            \\section{问题定义}
            设 $x \\in \\mathbb{R}^n$，目标是求解
            \\begin{equation}
              \\min_{x} \\; f(x) = \\frac{1}{2} \\lVert Ax - b \\rVert_2^2 .
              \\label{eq:objective}
            \\end{equation}

            """,
            "chapters/conclusion.tex": """
            % !TEX root = ../main.tex
            \\chapter{总结与展望}
            \\label{chap:conclusion}

            在这里总结全文。

            """,
            "references.bib": referencesBib,
            "figures/.keep": "",
        ])

    public static let blank = ProjectTemplate(
        id: "blank", title: "空白文档", subtitle: "ctexart · 只有最基本的结构", symbol: "doc",
        mainFile: "main.tex",
        files: [
            "main.tex": """
            % !TEX program = xelatex
            \\documentclass[UTF8]{ctexart}

            \\begin{document}

            在这里开始写作。

            \\end{document}

            """,
        ])

    /// 在 parent/name 创建项目，返回项目文件夹
    public static func create(_ template: ProjectTemplate, name: String, in parent: URL) throws -> URL {
        let root = parent.appendingPathComponent(name, isDirectory: true)
        let fm = FileManager.default
        if fm.fileExists(atPath: root.path) {
            let contents = (try? fm.contentsOfDirectory(atPath: root.path)) ?? []
            if !contents.filter({ !$0.hasPrefix(".") }).isEmpty {
                throw NSError(domain: "TeXFlow", code: 2, userInfo: [NSLocalizedDescriptionKey: "文件夹「\(name)」已存在且不是空的，请换一个名字。"])
            }
        }
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        for (path, content) in template.files {
            let url = root.appendingPathComponent(path)
            try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            if url.lastPathComponent == ".keep" { continue }
            try content.write(to: url, atomically: true, encoding: .utf8)
        }
        return root
    }
}
