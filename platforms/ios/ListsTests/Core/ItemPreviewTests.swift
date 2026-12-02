import Foundation
import Testing
@testable import Lists

struct ItemPreviewTests {
    @Test func rowPreviewReadsAsProse() {
        let body = """
        # Callout rendering

        > [!NOTE]
        > Portable ==highlight== text.

        - [ ] Buy milk
        1. First
        | A | B |
        | --- | --- |
        ---
        """
        let item = Item(type: .note, title: "Note", body: body, listId: "inbox")
        #expect(item.plainTextBody == "Callout rendering\nPortable highlight text.\nBuy milk\nFirst\n| A | B |")
    }
}
