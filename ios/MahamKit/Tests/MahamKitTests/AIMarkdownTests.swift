import Testing

@testable import MahamKit

/// The assistant's Markdown read as the web reads it (src/features/ai/markdown.tsx);
/// the expected values were worked out by the web's own `parseBlocks` and `inline`.
@Suite struct AIMarkdownTests {
  typealias B = AIMarkdown.Block
  typealias L = AIMarkdown.ListItem
  typealias I = AIMarkdown.Inline

  @Test func blocks() {
    let cases: [(String, [B])] = [
      ("Hello **world** and *you*.\nSecond line", [.paragraph(["Hello **world** and *you*.", "Second line"])]),
      ("# Title ##\n\nText", [.heading("Title"), .paragraph(["Text"])]),
      (
        "- one\n- two\n  - nested\n  more\n\n- three\n1. first",
        [
          .list(
            ordered: false, start: 1,
            items: [
              L(text: "one", ordered: false, children: []),
              L(text: "two", ordered: false, children: [L(text: "nested\nmore", ordered: false, children: [])]),
              L(text: "three", ordered: false, children: []),
            ]),
          .list(ordered: true, start: 1, items: [L(text: "first", ordered: true, children: [])]),
        ]
      ),
      (
        "+ plus\n* star",
        [
          .list(
            ordered: false, start: 1,
            items: [L(text: "plus", ordered: false, children: []), L(text: "star", ordered: false, children: [])])
        ]
      ),
      (
        "3. three\n4. four",
        [
          .list(
            ordered: true, start: 3,
            items: [L(text: "three", ordered: true, children: []), L(text: "four", ordered: true, children: [])])
        ]
      ),
      ("> quoted\n> again\n\nafter", [.quote(["quoted", "again"]), .paragraph(["after"])]),
      ("---\n***", [.rule, .rule]),
      ("| A | B |\n|---|:--:|\n| 1 | 2 |\n| x |", [.table(head: ["A", "B"], rows: [["1", "2"], ["x"]])]),
      ("```js\ncode here\n```\nafter", [.code("code here"), .paragraph(["after"])]),
      ("~~~\nunclosed", [.code("unclosed")]),
      ("line with | pipe but no table", [.paragraph(["line with | pipe but no table"])]),
    ]
    for (source, expected) in cases {
      #expect(AIMarkdown.blocks(source) == expected, "\(source)")
    }
  }

  @Test func inline() {
    let cases: [(String, [I])] = [
      ("a `code` b", [.text("a "), .code("code"), .text(" b")]),
      (
        "see [the docs](https://example.com/x) now",
        [.text("see "), .link(href: "https://example.com/x", [.text("the docs")]), .text(" now")]
      ),
      (
        "bad [link](http://example.com) and [js](javascript:alert(1))",
        [.text("bad "), .link(href: nil, [.text("link")]), .text(" and "), .link(href: nil, [.text("js")]), .text(")")]
      ),
      ("**bold _em_ inside**", [.strong([.text("bold "), .em([.text("em")]), .text(" inside")])]),
      ("snake_case_word and _real em_", [.text("snake_case_word and "), .em([.text("real em")])]),
      ("__under bold__ and *star em*", [.strong([.text("under bold")]), .text(" and "), .em([.text("star em")])]),
      ("[**bold link**](https://a.com/)", [.link(href: "https://a.com/", [.strong([.text("bold link")])])]),
      ("no markup at all", [.text("no markup at all")]),
      ("* not em *", [.text("* not em *")]),
    ]
    for (source, expected) in cases {
      #expect(AIMarkdown.inline(source) == expected, "\(source)")
    }
  }
}
