// Generates docs/media/deployment-decision-tree.svg: the whole deployment as one picture.
// Run: node tools/diagrams/decision-tree.js
const fs = require('fs'), path = require('path');
const W = 1000, H = 2250;
const C = {
  decision: { s: '#4453c4', f: '#eceefb' }, option: { s: '#8c95dc', f: '#ffffff' }, gate: { s: '#a65a0c', f: '#fbf1e3' },
  run: { s: '#0b7f72', f: '#e2f3f0' }, check: { s: '#2373b8', f: '#e7f0fa' }, file: { s: '#46536a', f: '#ffffff' },
};
const out = [];
const esc = s => String(s).replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;');
const isCode = t => !t.includes(' · ') && !t.includes('"') && /\.ps1|\.yaml|^config\//.test(t);

function box(cx, y, w, h, kind, title, sub = [], opts = {}) {
  const x = cx - w / 2, c = C[kind];
  out.push(`<rect x="${x}" y="${y}" width="${w}" height="${h}" rx="${kind === 'option' ? 10 : 8}" fill="${c.f}" stroke="${c.s}" stroke-width="${kind === 'option' ? 1.5 : 2}"/>`);
  const lines = [].concat(sub), th = 18, sh = 16, total = th + lines.length * sh, ty = y + (h - total) / 2 + 13;
  const tag = '';
  if (opts.tag) out.push(`<text x="${x + 14}" y="${y + 17}" class="tag" fill="${c.s}">${esc(opts.tag)}</text>`);
  out.push(`<text x="${cx}" y="${ty}" text-anchor="middle" class="${isCode(title) ? 'tc' : 't'}">${tag}${esc(title)}</text>`);
  lines.forEach((l, i) => out.push(`<text x="${cx}" y="${ty + th + i * sh}" text-anchor="middle" class="${isCode(l) ? 'sc' : 's'}">${esc(l)}</text>`));
}
function diamond(cx, cy, w, h, text) {
  const c = C.check;
  out.push(`<polygon points="${cx},${cy - h / 2} ${cx + w / 2},${cy} ${cx},${cy + h / 2} ${cx - w / 2},${cy}" fill="${c.f}" stroke="${c.s}" stroke-width="2"/>`);
  out.push(`<text x="${cx}" y="${cy + 5}" text-anchor="middle" class="t">${esc(text)}</text>`);
}
function line(pts, opts = {}) {
  const d = pts.map((p, i) => (i ? 'L' : 'M') + p[0] + ' ' + p[1]).join(' ');
  out.push(`<path d="${d}" fill="none" stroke="${opts.color || '#6b778c'}" stroke-width="1.8" ${opts.dash ? 'stroke-dasharray="6 4"' : ''} ${opts.arrow === false ? '' : `marker-end="url(#${opts.marker || 'a'})"`}/>`);
}
function label(x, y, t, cls = 'l', anchor = 'start') { out.push(`<text x="${x}" y="${y}" text-anchor="${anchor}" class="${cls}">${esc(t)}</text>`); }
function band(y1, y2, t) { out.push(`<rect x="20" y="${y1}" width="${W - 40}" height="${y2 - y1}" rx="14" class="band"/>`); label(62, y1 + 26, t, 'b'); }

// ---------------------------------------------------------------- header and legend
label(40, 46, 'AI Landing Zone: deployment decision tree', 'h');
label(40, 70, 'Every decision, what must be in place, and the command to run, from design to removal', 's');
const leg = [['decision', 'Decision'], ['option', 'Option'], ['gate', 'Must be in place'], ['run', 'Run'], ['check', 'Check the result']];
leg.forEach(([k, t], i) => { const x = 40 + i * 150; out.push(`<rect x="${x}" y="88" width="14" height="14" rx="3" fill="${C[k].f}" stroke="${C[k].s}" stroke-width="1.8"/>`); label(x + 22, 100, t, 's'); });

// ---------------------------------------------------------------- 1 Design
band(120, 650, '1 · DESIGN');
box(500, 150, 380, 48, 'decision', 'Do you already have a hub network?');
line([[500, 198], [500, 220], [190, 220], [190, 240]]); line([[500, 198], [500, 240]]); line([[500, 220], [810, 220], [810, 240]]);
box(190, 240, 270, 70, 'option', 'new', ['we deploy hub VNet, firewall,', 'Bastion and private DNS']);
box(500, 240, 270, 70, 'option', 'existing', ['your hub; we add peerings and', 'DNS links, never your firewall']);
box(810, 240, 270, 70, 'option', 'none', ['each spoke gets its own', 'firewall, Bastion and DNS']);
line([[190, 310], [190, 332], [500, 332], [500, 352]]); line([[500, 310], [500, 352]]);
box(500, 352, 380, 48, 'decision', 'Where does the AI Gateway run?');
line([[810, 310], [810, 452]], { dash: true, color: '#b5620f', marker: 'o' }); label(822, 385, 'only option', 'lo'); label(822, 401, 'without a hub', 'lo');
line([[500, 400], [500, 422], [190, 422], [190, 452]]); line([[500, 400], [500, 452]]); line([[500, 422], [790, 422], [790, 452]]);
box(190, 452, 270, 70, 'option', 'hub (default)', ['one shared gateway in the hub', 'aliases chat-dev, chat-prod']);
box(500, 452, 270, 70, 'option', 'dedicated', ['shared, in its own VNet and', 'subscription, peered to the hub']);
box(810, 452, 270, 70, 'option', 'perEnvironment', ['one gateway in each spoke', 'aliases chat, embeddings']);
line([[190, 522], [190, 556]]); line([[500, 522], [500, 556]]); line([[810, 522], [810, 556]]);
box(500, 556, 880, 74, 'decision', 'For each environment: dev · test · prod', ['spoke: new /21 or your existing VNet  ·  Log Analytics: new or your workspace', 'optional: jumpbox · gateway connection · test aliases (dev only) · registry · Container Apps']);

// ---------------------------------------------------------------- 2 Configure
band(670, 960, '2 · CONFIGURE');
line([[500, 630], [500, 700]]);
box(500, 700, 380, 48, 'decision', 'How do you write the configuration?');
line([[500, 748], [500, 770], [190, 770], [190, 790]]); line([[500, 748], [500, 790]]); line([[500, 770], [810, 770], [810, 790]]);
box(190, 790, 270, 70, 'option', 'wizard', ['New-LandingZoneConfig.ps1', 'answers questions, writes the file']);
box(500, 790, 270, 70, 'option', 'full template', ['landing-zone.example.yaml', 'every setting, commented']);
box(810, 790, 270, 70, 'option', 'example', ['existing-hub · existing-spoke', 'dedicated · per-environment']);
line([[190, 860], [190, 878], [810, 878], [810, 860]], { arrow: false }); line([[500, 860], [500, 898]]);
box(500, 898, 560, 46, 'file', 'config/landing-zone.yaml + config/landing-zone.env');

// ---------------------------------------------------------------- 3 Prepare, check, deploy, validate
band(980, 2030, '3–6 · PREPARE · CHECK · DEPLOY · VALIDATE');
line([[500, 944], [500, 1012]]);
box(500, 1012, 800, 74, 'gate', 'Prerequisites', ['Owner (or Contributor + RBAC Administrator) in every subscription · model quota · tools · .env filled', 'Existing hub: 9 privatelink.* DNS zones · firewall rules incl. TCP 6380 · a free /24 for the gateway'], { tag: 'MUST BE IN PLACE' });
line([[500, 1086], [500, 1112]]);
box(500, 1112, 460, 56, 'run', 'Initialize-Prerequisites.ps1', ['tools, sign-in, 17 resource providers → "Prerequisites are ready."']);
line([[500, 1168], [500, 1194]]);
box(500, 1194, 460, 56, 'run', 'Test-LandingZoneConfig.ps1', ['the pre-check: validates the file and Azure, changes nothing']);
line([[500, 1250], [500, 1270]]);
diamond(500, 1310, 260, 80, 'Pre-check PASSED?');
line([[370, 1310], [44, 1310], [44, 921], [220, 921]], { color: '#b3261e', marker: 'r' }); label(60, 1298, 'no (XX errors): fix the file', 'lr');
line([[500, 1350], [500, 1384]]); label(510, 1370, 'yes', 'ly');
box(500, 1384, 460, 56, 'run', 'Deploy-LandingZone.ps1 -WhatIf', ['preview every layer, changes nothing']);
line([[500, 1440], [500, 1466]]);
box(500, 1466, 640, 56, 'run', 'Deploy-LandingZone.ps1', ['monitoring → connectivity → AI platform → environments → insights → post-deploy']);
line([[500, 1522], [500, 1542]]);
diamond(500, 1582, 280, 80, 'Every layer Succeeded?');
line([[640, 1582], [920, 1582], [920, 1494], [820, 1494]], { color: '#b3261e', marker: 'r' }); label(656, 1570, 'no: fix, deploy again', 'lr');
line([[500, 1622], [500, 1656]]); label(510, 1642, 'yes', 'ly');
box(500, 1656, 640, 56, 'gate', 'After deploying', ['change the jumpbox password · add app teams to runtimePrincipals'], { tag: 'MUST BE IN PLACE' });
line([[500, 1712], [500, 1738]]);
box(500, 1738, 500, 56, 'run', 'Invoke-SmokeTest.ps1 -Environment <env>', ['resources · identity · isolation · limits · failover · MCP']);
line([[500, 1794], [500, 1814]]);
diamond(500, 1854, 240, 80, 'Tests passed?');
line([[620, 1854], [920, 1854], [920, 1766], [750, 1766]], { color: '#b3261e', marker: 'r' }); label(636, 1842, 'no: fix, run again', 'lr');
line([[500, 1894], [500, 1934]]); label(510, 1918, 'yes', 'ly');
box(500, 1934, 560, 56, 'check', 'Evidence report: PDF · HTML · Markdown', ['keep it as the acceptance record']);

// ---------------------------------------------------------------- 7-9 Run it
band(2050, 2230, '7–9 · RUN IT');
line([[500, 1990], [500, 2080], [190, 2080], [190, 2100]]); line([[500, 2080], [500, 2100]]); line([[500, 2080], [810, 2080], [810, 2100]]);
box(190, 2100, 270, 88, 'run', 'Monitor', ['dashboard · 3 workbooks · 8 alerts', 'Deploy-LandingZone.ps1 -Layer insights']);
box(500, 2100, 270, 88, 'run', 'Operate (day 2)', ['edit → pre-check → -WhatIf → deploy', 'then run the smoke tests again']);
box(810, 2100, 270, 88, 'run', 'Delete', ['Remove-LandingZone.ps1', '-WhatIf · -Environment · -All']);
label(500, 2210, '↺ every day 2 change goes back through the configuration (step 2)', 'lo', 'middle');

const svg = `<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 ${W} ${H}" width="${W}" height="${H}" font-family="Segoe UI, IBM Plex Sans, system-ui, sans-serif">
<title>AI Landing Zone: deployment decision tree</title>
<style>
.h{font:700 24px 'Segoe UI',sans-serif;fill:#17202e}.t{font:600 15px 'Segoe UI',sans-serif;fill:#17202e}.tc{font:600 14px Consolas,'Cascadia Mono',monospace;fill:#17202e}
.s{font:12.5px 'Segoe UI',sans-serif;fill:#46536a}.sc{font:12px Consolas,'Cascadia Mono',monospace;fill:#46536a}
.tag{font:700 10.5px 'Segoe UI',sans-serif;letter-spacing:1px}.b{font:700 12px 'Segoe UI',sans-serif;fill:#6b778c;letter-spacing:1.5px}
.band{fill:#f3f5f9;stroke:#e1e6ee}.l{font:12px 'Segoe UI',sans-serif;fill:#46536a}.lo{font:italic 12.5px 'Segoe UI',sans-serif;fill:#a65a0c}
.lr{font:600 12px 'Segoe UI',sans-serif;fill:#b3261e}.ly{font:600 12px 'Segoe UI',sans-serif;fill:#2e7d32}
</style>
<defs>
<marker id="a" viewBox="0 0 10 10" refX="9" refY="5" markerWidth="7" markerHeight="7" orient="auto-start-reverse"><path d="M0 0L10 5L0 10z" fill="#6b778c"/></marker>
<marker id="r" viewBox="0 0 10 10" refX="9" refY="5" markerWidth="7" markerHeight="7" orient="auto-start-reverse"><path d="M0 0L10 5L0 10z" fill="#b3261e"/></marker>
<marker id="o" viewBox="0 0 10 10" refX="9" refY="5" markerWidth="7" markerHeight="7" orient="auto-start-reverse"><path d="M0 0L10 5L0 10z" fill="#b5620f"/></marker>
</defs>
<rect width="${W}" height="${H}" fill="#ffffff"/>
${out.join('\n')}
</svg>
`;
const dest = path.join(__dirname, '..', '..', 'docs', 'media', 'deployment-decision-tree.svg');
fs.writeFileSync(dest, svg);
console.log('wrote ' + dest);
