import XCTest
@testable import TeXFlowCore

final class ThemePaletteTests: XCTestCase {
    func testIDsAreUniqueAndOldSettingsStillWork() {
        let ids = ThemePalette.all.map(\.id)
        XCTAssertEqual(Set(ids).count, ids.count)
        // 1.1 及以前存下的设置值必须还能找到
        for old in ["default", "github", "solarized", "nord"] {
            XCTAssertEqual(ThemePalette.named(old).id, old)
        }
        XCTAssertEqual(ThemePalette.named("不存在的主题").id, "default")
        XCTAssertEqual(ThemePalette.all.first?.id, "default")
    }

    func testContrastFormula() {
        XCTAssertEqual(ColorContrast.ratio(0x000000, 0xFFFFFF), 21, accuracy: 0.01)
        XCTAssertEqual(ColorContrast.ratio(0x777777, 0x777777), 1, accuracy: 0.001)
        XCTAssertEqual(ColorContrast.ratio(0x767676, 0xFFFFFF), 4.54, accuracy: 0.01)
    }

    /// 正文要清楚，语法颜色不能淡到看不见，选中的文字也要看得清
    func testEveryThemeIsReadable() {
        // Solarized 照原版配色，原版的个别颜色对比度略低
        let classic: Set<String> = ["solarized"]
        for p in ThemePalette.all {
            for (variant, c) in [("light", p.light), ("dark", p.dark)] {
                let name = "\(p.id) \(variant)"
                XCTAssertGreaterThanOrEqual(ColorContrast.ratio(c.foreground, c.background), 4.5, name)
                XCTAssertGreaterThanOrEqual(ColorContrast.ratio(c.foreground, c.selection), 3.0, name)
                XCTAssertGreaterThanOrEqual(ColorContrast.ratio(c.comment, c.background), 2.4, name)
                let minimum = classic.contains(p.id) ? 2.9 : 3.0
                for (i, color) in c.syntaxColors.enumerated() {
                    XCTAssertGreaterThanOrEqual(ColorContrast.ratio(color, c.background), minimum, "\(name) #\(i)")
                }
            }
        }
    }

    func testLightAndDarkVariantsMatchTheirNames() {
        for p in ThemePalette.all {
            XCTAssertGreaterThan(ColorContrast.luminance(p.light.background), 0.5, p.id)
            XCTAssertLessThan(ColorContrast.luminance(p.dark.background), 0.05, p.id)
            XCTAssertGreaterThan(p.light.bracketMatchAlpha, 0)
            XCTAssertLessThanOrEqual(p.dark.bracketMatchAlpha, 1)
        }
    }
}
