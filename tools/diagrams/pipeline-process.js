// Generates docs/media/pipeline-process.svg: the whole CI/CD process on one page. Top: how a change travels to
// Azure, one row per situation. Bottom: what each of the three pipelines does and where it waits for an approval.
// Run: node tools/diagrams/pipeline-process.js
const fs = require('fs'), path = require('path');
const W = 1200, H = 1224;
const C = { you: '#b5620f', auto: '#2357a8', box: '#46536a', stop: '#a3262a', ok: '#2b7a4b' };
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
  out.push(`<path d="${d}" fill="none" stroke="${C[kind]}" stroke-width="2.4" marker-end="url(#m-${kind})"/>`);
}
function step(x, y, n) {
  out.push(`<circle cx="${x}" cy="${y}" r="13" fill="${C.you}"/>`);
  text(x, y + 5, n, 'n', 'middle');
}
const gate = (x, y, w, sub) => box(x, y, w, 70, 'You approve', [sub], '#fdf0e1', C.you);

// ---- header ----------------------------------------------------------------------------------------------------
text(30, 40, 'The whole process: from a change to Azure', 'h');
text(30, 66, 'Orange: you do it. Blue: happens by itself. Follow one row at a time, from left to right.');

// ---- 1. how a change travels: one row per situation ---------------------------------------------------------------
text(30, 106, '1. How a change reaches Azure', 'z');
const BW = 150, BH = 74, col = i => 40 + i * 242.5;
const place = {
  original: ['Original repository', ['on GitHub']],
  mine: ['Private repository', ['yours, on GitHub']],
  machine: ['Your machine', ['a folder'], '#fff8ef', C.you],
  azure: ['Your Azure', ['after you approve'], '#eef6f2', C.ok],
};
function row(ry, title, sub, first, places, steps, note) {
  rect(20, ry, 1160, 150, '#f7f9fc', '#c9d1dc', 1.2, 14);
  text(40, ry + 28, title, 'p'); text(40 + title.length * 8.6 + 18, ry + 28, sub, 'k');
  const by = ry + 54, mid = by + BH / 2;
  places.forEach((k, i) => box(col(first + i), by, BW, BH, ...place[k]));
  steps.forEach((lines, i) => {
    const x1 = col(first + i) + BW, x2 = col(first + i + 1);
    arrow([[x1, mid], [x2 - 3, mid]], 'you');
    step((x1 + x2) / 2, mid - 22, String(i + 1));
    lines.forEach((l, k) => text((x1 + x2) / 2, mid + 19 + k * 16, l, l.startsWith('git') ? 'cs' : 's', 'middle'));
  });
  (note || []).forEach((l, i) => text(40, by + 32 + i * 20, l, 'k'));
}
row(120, 'The first time', 'you clone once, to create the folder on your machine. No pull.', 0,
  ['original', 'mine', 'machine', 'mine', 'azure'], [['import'], ['git clone'], ['git push', '(your settings)'], ['Run pipeline']]);
row(284, 'Later: the original has an update', 'you pull it into the folder you already have. No clone.', 1,
  ['original', 'machine', 'mine', 'azure'], [['git pull'], ['git push'], ['Run pipeline', '(if needed)']], ['Your private repository', "doesn't get updates", 'by itself.']);
row(448, 'Later: you change your own settings', 'no clone, no pull.', 2,
  ['machine', 'mine', 'azure'], [['git commit', 'git push'], ['Run pipeline']], ['Edit landing-zone.yaml in the folder first.', 'The pipeline reads your private repository,', 'never your machine.']);

out.push('<g transform="translate(0 130)">');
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

lane(872, 208, 'ailz-pull-request', 'only for teams: checks a change before it goes into main, the version everyone uses', '#f4f4f6');
text(40, 926, 'A pull request is a question to your team on GitHub: "I changed this file. Can it go into main?"', 'k');
chain(944, [
  { x: 40, w: 164, t: 'You change a file', l: ['on a branch (a side copy)'], fill: '#fff8ef', stroke: C.you },
  { x: 231, w: 164, t: 'You ask', l: ['open a pull request'], fill: '#fff8ef', stroke: C.you },
  { x: 422, w: 164, t: 'This pipeline checks', l: ['the files, by itself'], fill: '#e8eefb', stroke: C.auto },
  { x: 613, w: 164, t: 'GitHub shows', l: ['green check or red cross'] },
  { x: 804, w: 164, t: 'A teammate decides', l: ['reads it, clicks Merge'], fill: '#fff8ef', stroke: C.you },
  { x: 995, w: 165, t: 'The change is in main', l: ['Azure: not changed yet'] },
]);
text(40, 1042, 'To change Azure, someone then runs ailz-deploy.', 'k');
text(40, 1064, 'Working alone? Push straight to main. You need no pull request, and this pipeline never starts.', 'k');
out.push('</g>');

// ---- write ------------------------------------------------------------------------------------------------------
const marker = k => `<marker id="m-${k}" viewBox="0 0 10 10" refX="9" refY="5" markerWidth="6.5" markerHeight="6.5" orient="auto"><path d="M0 0L10 5L0 10z" fill="${C[k]}"/></marker>`;
out.unshift(`<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 ${W} ${H}" width="${W}" height="${H}" role="img" aria-label="The whole CI/CD process: how a change reaches Azure, and what each pipeline does" font-family="Segoe UI, IBM Plex Sans, system-ui, sans-serif">
<style>
.h{font-size:23px;font-weight:600;fill:#1b1f24}.z{font-size:17px;font-weight:600;fill:#1b1f24}.p{font-size:16px;font-weight:700;fill:#1b1f24}
.t{font-size:14.5px;font-weight:600;fill:#1b1f24}.s{font-size:13px;fill:#3d4653}.k{font-size:14px;fill:#2b3440}.kb{font-size:14px;font-weight:600;fill:#2b3440}
.cs{font-size:13px;font-weight:600;fill:#0b3d78;font-family:Consolas,Menlo,monospace}.n{font-size:14px;font-weight:700;fill:#ffffff}
</style>
<defs>${['you', 'auto'].map(marker).join('')}</defs>
<rect width="${W}" height="${H}" fill="#ffffff"/>`);
out.push('</svg>\n');
const file = path.join(__dirname, '../../docs/media/pipeline-process.svg');
fs.writeFileSync(file, out.join('\n'));
console.log('Wrote ' + file);
