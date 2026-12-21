// Puts the note editor (web/public/js/richtext.js + noteeditor.js + css/noteeditor.css) into the Mac and iPhone apps as one
// self-contained page, so all three have the same editor and it works offline.
//   node scripts/embed-note-editor.mjs           writes Sources/Shared/NoteEditorPage.swift
//   node scripts/embed-note-editor.mjs --check   fails if that file is out of date (part of the web tests)
import { readFileSync, writeFileSync } from 'node:fs';
const root = new URL('..', import.meta.url), read = p => readFileSync(new URL(p, root), 'utf8');
const plain = s => s.replace(/^import [\s\S]*? from '[^']+';\n/gm, '').replace(/^export /gm, '');
const css = `
:root { --panel: #1d2229; --bg: #14181d; --raised: #1d2229; --text: rgba(255,255,255,.88); --muted: rgba(255,255,255,.55); --faint: rgba(255,255,255,.3);
  --line: rgba(255,255,255,.12); --line-strong: rgba(255,255,255,.22); --accent: #82a8ef; --accent-soft: rgba(130,168,239,.15); --shadow: 0 6px 20px rgba(0,0,0,.45); color-scheme: dark; }
@media (prefers-color-scheme: light) { :root { --panel: #fff; --bg: #fff; --raised: #fff; --text: rgba(0,0,0,.86); --muted: rgba(0,0,0,.55); --faint: rgba(0,0,0,.32);
  --line: rgba(0,0,0,.12); --line-strong: rgba(0,0,0,.2); --accent: #3366cc; --accent-soft: rgba(51,102,204,.12); --shadow: 0 6px 20px rgba(0,0,0,.18); color-scheme: light; } }
html, body { margin: 0; height: 100%; background: transparent; overflow: hidden; -webkit-text-size-adjust: 100%; }
body { display: flex; font-family: var(--font, -apple-system), -apple-system, sans-serif; }
.ne-bar { cursor: default; -webkit-user-select: none; }
`;
// The app calls cadence.show(note) whenever its note changes, and hears back through the "note" message handler.
const bridge = `
const post = m => webkit.messageHandlers.note.postMessage(m);
let open = null;   // { id, docRev: the synced version of the note its text came from, editor }
window.cadence = {
  show({ id, rich, body, docRev, font, size, focus }) {
    document.documentElement.style.setProperty('--font', font ? JSON.stringify(font) : '-apple-system');
    const blocks = noteBlocks({ rich, body });
    if (open && open.id !== id) { open.editor.destroy(); open = null; }
    if (!open) {
      const mine = open = { id, docRev };
      mine.editor = createNoteEditor(document.body, { blocks, wait: 150, onOpen: url => post({ type: 'open', url }),
        onChange: b => post({ type: 'change', id, blocks: JSON.stringify(b), docRev: mine.docRev || '' }) });
    } else if (!open.editor.dirty && !open.editor.composing) {
      open.docRev = docRev;
      if (!sameBlocks(open.editor.blocks, blocks)) open.editor.setBlocks(blocks);
    }
    open.editor.body.style.fontSize = size ? size + 'px' : '';
    if (focus) open.editor.focus('start');
  },
  focus() { open?.editor.focus('start'); },
  flush() { open?.editor.flush(); return true; },
};
post({ type: 'ready' });
`;
const html = `<!doctype html><html><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1, maximum-scale=1">
<meta http-equiv="Content-Security-Policy" content="default-src 'none'; style-src 'unsafe-inline'; script-src 'unsafe-inline'">
<style>${css}${read('web/public/css/noteeditor.css')}</style></head><body><script type="module">
${plain(read('web/public/js/richtext.js'))}
${plain(read('web/public/js/noteeditor.js'))}
${bridge}</script></body></html>`;
if (/"""#|<\/script>[\s\S]*<\/script>/.test(html)) throw new Error('The editor contains text that would end the Swift string or the script early.');
const swift = `// Made by scripts/embed-note-editor.mjs from web/public/js/richtext.js, noteeditor.js and css/noteeditor.css. Don't edit it here.
enum NoteEditorPage {
    static let html = #"""
${html.replace(/\r/g, '')}
"""#
}
`;
const out = new URL('Sources/Shared/NoteEditorPage.swift', root);
if (process.argv.includes('--check')) {
  let now = ''; try { now = readFileSync(out, 'utf8'); } catch { /* not made yet */ }
  if (now !== swift) { console.log('FAIL the note editor in the apps is out of date: node scripts/embed-note-editor.mjs'); process.exit(1); }
  console.log('the note editor in the apps is up to date');
} else { writeFileSync(out, swift); console.log(`wrote ${out.pathname}`); }
