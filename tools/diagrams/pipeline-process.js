// Generates docs/media/pipeline-process.svg: the whole CI/CD process on one page. Top: how a change travels from the
// original repository to Azure. Bottom: what each of the three pipelines does and where it waits for an approval.
// Run: node tools/diagrams/pipeline-process.js
const fs = require('fs'), path = require('path');
const W = 1200, H = 1010;
const C = { you: '#b5620f', auto: '#2357a8', once: '#6b778c', box: '#46536a', stop: '#a3262a', ok: '#2b7a4b' };
const out = [];
const esc = s => String(s).replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;');
const text = (x, y, t, cls = 's', anchor = 'start') => out.push(`<text x="${x}" y="${y}" text-anchor="${anchor}" class="${cls}">${esc(t)}</text>`);
const rect = (x, y, w, h, fill, stroke, sw = 1.6, rx = 10) => out.push(`<rect x="${x}" y="${y}" width="${w}" height="${h}" rx="${rx}" fill="${fill}" stroke="${stroke}" stroke-width="${sw}"/>`);

function box(x, y, w, h, title, lines = [], fill = '#ffffff', stroke = C.box) {
  rect(x, y, w, h, fill, stroke);
  const top = y + (h - (16 + lines.length * 18)) / 2 + 14;
  text(x + w / 2, top, title, 't', 'middle');
  lines.forEach((l, i) => text(x + w / 2, top + 20 + i * 18, l, 's', 'middle'));
}
function arrow(pts, kind) {
  const d = pts.map((p, i) => (i ? 'L' : 'M') + p[0] + ' ' + p[1]).join(' ');
  out.push(`<path d="${d}" fill="none" stroke="${C[kind]}" stroke-width="2.4"${kind === 'once' ? ' stroke-dasharray="7 5"' : ''} marker-end="url(#m-${kind})"/>`);
}
function step(x, y, n) {
  out.push(`<circle cx="${x}" cy="${y}" r="13" fill="${C.you}"/>`);
  text(x, y + 5, n, 'n', 'middle');
}
const gate = (x, y, w, sub) => box(x, y, w, 70, 'You approve', [sub], '#fdf0e1', C.you);

// ---- header and legend ------------------------------------------------------------------------------------------
text(30, 40, 'The whole process: from a change to Azure', 'h');
[['you', 'You do it', 30], ['auto', 'Happens by itself', 160], ['once', 'Only once, at the start', 345]].forEach(([k, t, x]) => {
  out.push(`<line x1="${x}" y1="66" x2="${x + 34}" y2="66" stroke="${C[k]}" stroke-width="2.6"${k === 'once' ? ' stroke-dasharray="7 5"' : ''}/>`);
  text(x + 42, 70, t);
});

// ---- 1. how a change travels ------------------------------------------------------------------------------------
rect(20, 92, 1160, 372, '#f7f9fc', '#c9d1dc', 1.2, 14);
text(40, 122, '1. How a change reaches Azure', 'z');
const y = 205, h = 112, w = 176, xs = [40, 276, 512, 748, 984];
box(xs[0], y, w, h, 'Original repository', ['GitHub', 'fixes and new versions']);
box(xs[1], y, w, h, 'Your machine', ['your copy of the files,', 'in a folder'], '#fff8ef', C.you);
box(xs[2], y, w, h, 'Your private repository', ['GitHub: the code and', 'your landing-zone.yaml']);
box(xs[3], y, w, h, 'Azure DevOps', ['runs the pipelines']);
box(xs[4], y, w, h, 'Your Azure', ['hub, AI Gateway,', 'environments'], '#eef6f2', C.ok);
const mid = y + h / 2;
arrow([[xs[0] + w, mid], [xs[1] - 3, mid]], 'you'); step(246, mid - 24, '1');
arrow([[xs[1] + w, mid - 14], [xs[2] - 3, mid - 14]], 'you'); step(482, mid - 38, '2');
arrow([[xs[2] + w, mid], [xs[3] - 3, mid]], 'auto');
arrow([[xs[3] + w, mid], [xs[4] - 3, mid]], 'auto');
// once: import (above) and clone (below the push arrow)
arrow([[xs[0] + w / 2, y], [xs[0] + w / 2, 168], [xs[2] + w / 2, 168], [xs[2] + w / 2, y - 3]], 'once');
text(364, 160, 'import (Step 1 of the guide)', 's', 'middle');
arrow([[xs[2], mid + 26], [xs[1] + w + 3, mid + 26]], 'once');
text(482, mid + 45, 'clone', 's', 'middle');
// the person at the run form
step(xs[3] + w / 2, y - 22, '3');
text(xs[3] + w / 2 + 20, y - 17, 'Run pipeline');
text(xs[3] + w + 30, mid - 10, 'after', 's', 'middle'); text(xs[3] + w + 30, mid + 20, 'approval', 's', 'middle');

const notes = [
  ['1', 'git pull <original repository>', 'Brings the original\'s updates to your machine. Nothing reaches you until you do this.'],
  ['2', 'git push', 'Sends your machine\'s version (updates, or your own changes after a commit) to your private repository.'],
  ['3', 'Run pipeline', 'The pipeline reads your private repository, never your machine. Azure changes only when you run it and approve.'],
];
notes.forEach(([n, cmd, t], i) => { const ny = 352 + i * 37; step(56, ny, n); text(80, ny + 5, cmd, 'c'); text(330, ny + 5, t, 'k'); });

// ---- 2. the three pipelines -------------------------------------------------------------------------------------
text(30, 504, '2. What each pipeline does', 'z');
function lane(ly, lh, name, sub, fill) {
  rect(20, ly, 1160, lh, fill, '#c9d1dc', 1.2, 14);
  text(40, ly + 28, name, 'p'); text(40 + name.length * 9.6 + 14, ly + 28, sub, 's');
}
const chain = (ly, items) => {
  let prev = null;
  items.forEach(it => {
    if (prev) arrow([[prev.x + prev.w, ly + 35], [it.x - 3, ly + 35]], 'auto');
    it.gate ? gate(it.x, ly, it.w, it.sub) : box(it.x, ly, it.w, 70, it.t, it.l, it.fill, it.stroke);
    prev = it;
  });
};
lane(520, 190, 'ailz-deploy', 'previews, deploys and tests', '#eef2f8');
chain(562, [
  { x: 40, w: 112, t: 'You click', l: ['Run pipeline'], fill: '#fff8ef', stroke: C.you },
  { x: 176, w: 100, t: 'Validate', l: ['the files'] },
  { x: 300, w: 116, t: 'Prerequisites', l: ['Azure services'] },
  { x: 440, w: 116, t: 'Pre-check', l: ['capacity, roles'] },
  { x: 580, w: 116, t: 'Preview', l: ['changes nothing'] },
  { x: 720, w: 104, gate: true, sub: 'shared layers' },
  { x: 848, w: 116, t: 'Shared layers', l: ['hub, AI Gateway'] },
]);
// second half: wraps to the approval and the environments on the right
arrow([[964, 597], [985, 597]], 'auto');
gate(988, 562, 172, 'each environment but dev');
arrow([[1074, 632], [1074, 649]], 'auto');
box(848, 652, 312, 46, '', [], '#eef6f2', C.ok);
text(1004, 671, 'Each environment, one after the other', 't', 'middle');
text(1004, 689, 'deploy, smoke tests, agents if you ticked them', 's', 'middle');
arrow([[638, 632], [638, 654]], 'auto');
text(638, 673, '"Stop after the preview" ticked: ends here,', 's', 'middle');
text(638, 691, 'nothing is deployed', 's', 'middle');

lane(726, 130, 'ailz-teardown', 'deletes', '#fbf0f0');
chain(768, [
  { x: 40, w: 112, t: 'You click', l: ['Run pipeline'], fill: '#fff8ef', stroke: C.you },
  { x: 176, w: 240, t: 'Check what to delete', l: ['lists it, deletes nothing'] },
  { x: 440, w: 116, gate: true, sub: 'read the list' },
  { x: 580, w: 116, t: 'Delete', l: ["can't be undone"], stroke: C.stop },
]);
text(724, 794, 'one environment:', 'kb'); text(850, 794, 'the hub, AI Gateway and dashboard stay', 'k');
text(724, 820, 'everything:', 'kb'); text(850, 820, 'all environments and the shared layers', 'k');

lane(872, 124, 'ailz-pull-request', 'checks a change to the code; never signs in to Azure', '#f4f4f6');
chain(912, [
  { x: 40, w: 236, t: 'Someone opens a pull request', l: ['to main; starts by itself'] },
  { x: 300, w: 256, t: 'Checks the files', l: ['Bicep builds, script syntax'] },
  { x: 580, w: 244, t: 'Result on GitHub', l: ['green check or red cross'] },
]);
text(852, 942, 'Working alone and pushing straight', 'k'); text(852, 962, 'to main? It never starts. That\'s fine.', 'k');

// ---- write ------------------------------------------------------------------------------------------------------
const marker = k => `<marker id="m-${k}" viewBox="0 0 10 10" refX="9" refY="5" markerWidth="6.5" markerHeight="6.5" orient="auto"><path d="M0 0L10 5L0 10z" fill="${C[k]}"/></marker>`;
out.unshift(`<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 ${W} ${H}" width="${W}" height="${H}" role="img" aria-label="The whole CI/CD process: how a change reaches Azure, and what each pipeline does" font-family="Segoe UI, IBM Plex Sans, system-ui, sans-serif">
<style>
.h{font-size:23px;font-weight:600;fill:#1b1f24}.z{font-size:17px;font-weight:600;fill:#1b1f24}.p{font-size:16px;font-weight:700;fill:#1b1f24}
.t{font-size:14.5px;font-weight:600;fill:#1b1f24}.s{font-size:13px;fill:#3d4653}.k{font-size:14px;fill:#2b3440}.kb{font-size:14px;font-weight:600;fill:#2b3440}
.c{font-size:14px;font-weight:600;fill:#1b1f24;font-family:Consolas,Menlo,monospace}.n{font-size:14px;font-weight:700;fill:#ffffff}
</style>
<defs>${['you', 'auto', 'once'].map(marker).join('')}</defs>
<rect width="${W}" height="${H}" fill="#ffffff"/>`);
out.push('</svg>\n');
const file = path.join(__dirname, '../../docs/media/pipeline-process.svg');
fs.writeFileSync(file, out.join('\n'));
console.log('Wrote ' + file);
