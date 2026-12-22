import Foundation
import Testing
@testable import EditItCore

@Suite struct ContentDetectorTests {
    @Test(arguments: [
        ("سلام دنیا", true), ("# عنوان\n\ntext in English here", true), ("۱. سلام", true), ("«گزارش» of the day", true),
        ("Hello world", false), ("Odoo یک نرم‌افزار خوب است", true), ("The word سلام means hello", false),
        ("https://example.com/a/b این لینک را ببین", true), ("שלום world", true), ("日本語 テキスト", false),
    ])
    func direction(text: String, expected: Bool) {
        #expect(ContentDetector.isRightToLeft(text) == expected)
    }

    @Test(arguments: ["", "  \n", "123 - 45", "۱۲۳ ؟ 🙂"])
    func noWords(text: String) { #expect(ContentDetector.isRightToLeft(text) == nil) }

    @Test(arguments: [
        ("markdown", "# Title\n\nSome text."),
        ("markdown", "# عنوان\n\nاین متن **مهم** است.\n\n- یک\n- دو"),
        ("markdown", "Intro\n\n```python\nimport os\ndef f():\n    print(1)\n```\n"),
        ("markdown", "| a | b |\n|---|---|\n| 1 | 2 |"),
        ("markdown", "See [the site](https://example.com) for **more**."),
        ("markdown", "- [ ] buy milk\n- [x] call"),
        ("markdown", "---\nname: x\ndescription: y\n---\n\n# Head\n\nBody text."),
        ("json", "{\"a\": 1, \"b\": [1, 2]}"), ("json", "[1, 2, 3]"), ("json", "{\n  // note\n  \"a\": 1\n}\n".replacingOccurrences(of: "  // note\n", with: "")),
        ("json", "{ \"unfinished\": [1,"),
        ("html", "<!DOCTYPE html>\n<html></html>"), ("html", "<div class=\"a\">\n  <p>Hi</p>\n</div>"),
        ("xml", "<?xml version=\"1.0\"?><a/>"), ("php", "<?php echo 1;"), ("shell", "#!/bin/zsh\nls"),
        ("shell", "# comment\nexport A=1\nif [ -f x ]; then\n  echo hi\nfi"),
        ("python", "# comment\n\nimport os\n\ndef main():\n    print('x')"),
        ("javascript", "const a = 1;\nfunction f() {\n  console.log(a)\n}"),
        ("typescript", "export interface User {\n  name: string;\n  age: number;\n}"),
        ("swift", "import Foundation\n\nstruct A {\n    let x = 1\n    func go() {\n    }\n}"),
        ("go", "package main\n\nimport \"fmt\"\n\nfunc main() {\n\tfmt.Println(1)\n}"),
        ("rust", "use std::io;\n\nfn main() {\n    let mut x = 1;\n    println!(\"{}\", x);\n}"),
        ("cpp", "#include <iostream>\nint main() {\n  std::cout << 1;\n}"),
        ("c", "#include <stdio.h>\nint main() {\n  printf(\"x\");\n}"),
        ("java", "package a.b;\n\npublic class A {\n  public static void main(String[] a) {}\n}"),
        ("sql", "SELECT id, name\nFROM users\nWHERE id = 3;"),
        ("css", "body {\n  color: red;\n  margin: 0;\n}\n.a {\n  width: 1px;\n}"),
        ("dockerfile", "FROM node:20\nWORKDIR /app\nCOPY . .\nRUN npm ci"),
        ("yaml", "# config\n\nname: app\nservices:\n  web:\n    image: x"),
        ("toml", "[package]\nname = \"a\"\nversion = \"1\""),
        ("diff", "diff --git a/x b/x\n--- a/x\n+++ b/x"),
    ])
    func format(id: String, text: String) { #expect(ContentDetector.language(of: text)?.id == id) }

    @Test(arguments: [
        "", "hi", "سلام، خوبی؟ فردا ساعت ۵ می‌آیم.", "Hello there.\nHow are you?\n\nBye", "- milk\n- eggs\n- bread",
        "Name: Reza\nPhone: 123\nCity: X", "[1] first note\n[2] second note", "1. a\n2. b", "a, b, c\n1, 2, 3",
        "From the start, I said:\nplease select one from the list.", "https://example.com/some/page",
        "Update the plan today\nselect the best one\nand let me know",
    ])
    func plainText(text: String) { #expect(ContentDetector.language(of: text) == nil) }

    @Test func costDoesNotGrowWithTheText() {
        let text = String(repeating: "Hello **big** world, foo bar: baz\n", count: 300_000)
        _ = ContentDetector.language(of: "warm up the patterns")
        let took = ContinuousClock().measure {
            _ = ContentDetector.language(of: text)
            _ = ContentDetector.isRightToLeft(text)
        }
        print("detection of \(text.utf8.count) bytes:", took)
        #expect(took < .milliseconds(200))
    }
}
