# Document preview page

Source of `assets/preview/preview.js`, the page the app's file preview
(`lib/features/project/file_preview.dart`) loads into a WebView to show Word,
Excel, PowerPoint, PDF and SVG files. It uses the same renderers as the
desktop app (docx-preview, SheetJS, pptx-preview, pdf.js).

    cd web_preview && npm install && npm run build

The build output is committed; rebuild after changing `src/preview.js` or
updating the libraries. `preview.js.LEGAL.txt` holds the bundled licenses.
