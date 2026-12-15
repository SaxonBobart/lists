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

    @Test func tablePreviewSummarisesTheRealHeaderAndSearchRetainsEachCell() {
        let body = """
        ## Quotes
        Ask about delivery.

        | Model | Year | Asking | Location |
        | --- | ---: | ---: | --- |
        | Mazda 3 | 2017 | 11000 | North |
        | Jazz | 2018 | 12500 | West |

        Call the seller.
        """
        let item = Item(type: .note, title: "Quotes", body: body, listId: "inbox")
        #expect(NotesOverview.preview(item) == "Ask about delivery.\nTable · 2 rows · Model, Year, Asking…")
        #expect(NotesOverview.preview(item, compact: true).contains("Table · 2 rows · Model, Year, Asking…"))
        #expect(NotesOverview.preview(item, lines: 1) == "Ask about delivery.")
        #expect(NotesOverview.matchedExcerpt(in: item, plainText: item.plainTextBody,
                                             query: "Jazz", list: nil) == "Jazz · 2018 · 12500 · West")
        #expect(item.body == body)
        #expect(item.plainTextBody.contains("| Mazda 3 |"))
    }

    @Test func completeSentencesStandAloneWithoutDroppingShortListRowsOrSearchResults() {
        let introduction = "Allow for delivery charges in the quote."
        let second = "Ask the driver"
        var note = Item(type: .note, title: "Estimate",
                        body: "## Estimate\n\(introduction)\n\n- \(second)", listId: "inbox")
        #expect(NotesOverview.preview(note, compact: true) == introduction)
        #expect(NotesOverview.preview(note) == introduction + "\n" + second)
        let longer = "Allow for delivery charges in the quote before sending it for review."
        note.body = longer + "\n\n" + second
        #expect(NotesOverview.preview(note) == longer)
        #expect(NotesOverview.preview(note, compact: true) == longer)
        #expect(NotesOverview.matchedExcerpt(in: note, plainText: note.plainTextBody,
                                             query: "driver", list: nil) == second)
        note.body = "- Call.\n- Pay.\n- Collect."
        #expect(NotesOverview.preview(note, compact: true) == "Call. · Pay. · Collect.")
    }

    @Test func excerptsRespectCodeLiteralPipesAndPortableMedia() {
        let body = """
        ![Door](../../Attachments/photo.png)
        Before | after
        ~~~
        | A | B |
        | --- | --- |
        | 1 | 2 |
        ~~~
        """
        let item = Item(type: .task, title: "Examples", body: body, listId: "inbox")
        #expect(NotesOverview.preview(item) == "Before | after\n| A | B |")
        #expect(NotesOverview.preview(item, lines: 1) == "Before | after")
        #expect(MarkdownMediaReference.distinctReferences(in: item.body).count == 1)
    }

    @Test func rowSpeechEndsAtTwoLinesAndTruncatesAtGraphemeBoundaries() {
        var item = Item(type: .event, title: "Call", body: "## Summary\n- [ ] Talk to Pat\n- [ ] More",
                        listId: "inbox")
        #expect(NotesOverview.preview(item) == "Summary\nTalk to Pat")
        item.body = "\n" + String(repeating: "🌿", count: 6000) + "\nMore"
        #expect(NotesOverview.preview(item) == String(repeating: "🌿", count: 143) + "…")
        item.body = "| Plan | Cost |\n| --- | --- |\n| **Trip** | 340 |\n"
        #expect(NotesOverview.preview(item) == "Table · 1 row · Plan, Cost")
        item.body += String(repeating: "| Train | 12 |\n", count: 600)
        #expect(NotesOverview.preview(item) == "Table · Plan, Cost")
        item.body = "![Map](../Attachments/map.png)\n[Directions](Home.md \"lists:item:\(item.id)\")"
        #expect(NotesOverview.preview(item) == "Directions")
    }
}
