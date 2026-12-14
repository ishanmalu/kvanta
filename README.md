# Kvanta

Handwritten maths and physics notes for iPad and iPhone. SwiftUI + PencilKit.

- Notebooks, single pages and an infinite whiteboard, sorted into folders and tags
- Ink that does maths: write a sum and get the answer, with units and variables
- Box any steps to check them, graph them, turn them into typed text or a flashcard
- Flashcards with spaced review, exam countdowns and a study timer
- Ruler, protractor, compass and axes; links between pages; find inside a notebook
- Side-by-side notebooks, page templates from your own pages, Face ID lock
- Automatic dated backups to a folder you choose

## Build

Needs Xcode and [XcodeGen](https://github.com/yonaskolb/XcodeGen).

```bash
xcodegen generate
./install.sh        # build and install on a connected device
./build-ipa.sh      # unsigned .ipa for AltStore
```

`web/` is the optional companion site (Vercel) for viewing notes and sending PDFs to the app.
