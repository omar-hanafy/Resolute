import Foundation
import Testing
@testable import ResoluteApp
@testable import ResoluteKit

/// What the Add Resolution sheet does with a typed width before Add is pressed: the height
/// follows it on every keystroke, so the width is bounded as soon as it is read.
@Suite struct AddResolutionInputTests {
    let wide = AspectChoice.ratio(AspectRatio(width: 16, height: 9))
    /// A 2560 × 2880 panel's own ratio, which the sheet offers first on such a display.
    let tall = AspectChoice.ratio(AspectRatio(width: 2560, height: 2880))

    @Test func theHeightFollowsTheWidth() {
        #expect(wide.height(followingWidth: "2560") == "1440")
        #expect(wide.height(followingWidth: " 1920 ") == "1080")
        #expect(tall.height(followingWidth: "2560") == "2880")
        #expect(tall.height(followingWidth: "65535") == "73727")
    }

    /// A pasted 19-digit width on a tall panel ended the app: the height it asked for is
    /// more than an Int holds. A width that is not a size now leaves the height alone.
    @Test(arguments: ["9000000000000000000", "9223372036854775807", "65536", "0", "-1920", "19x0", "", "99999999999999999999"])
    func aWidthThatIsNotASizeLeavesTheHeightAlone(width: String) {
        #expect(tall.height(followingWidth: width) == nil)
        #expect(wide.height(followingWidth: width) == nil)
        #expect(AspectChoice.ratio(AspectRatio(width: 1, height: 1)).height(followingWidth: width) == nil)
    }

    @Test func anyLeavesTheHeightToThePerson() {
        #expect(AspectChoice.any.height(followingWidth: "2560") == nil)
    }

    @Test func readsOneSideWithTheBoundEverySizeHas() {
        #expect(ResolutionInput.dimension("1") == 1)
        #expect(ResolutionInput.dimension(" 2560 ") == 2560)
        #expect(ResolutionInput.dimension("65535") == ModeQuery.maximumDimension)
        for text in ["65536", "9000000000000000000", "0", "-1", "25 60", "2560.0", ""] {
            #expect(ResolutionInput.dimension(text) == nil, "\(text)")
        }
    }

    /// The sheet opens on a ratio only when the size it opens on has it, whatever the size.
    @Test func matchingNeverTraps() {
        #expect(tall.matches(width: 2560, height: 2880))
        #expect(!tall.matches(width: .max, height: 2880))
        #expect(!AspectChoice.ratio(AspectRatio(width: 1, height: 1)).matches(width: .min, height: 0))
    }
}
