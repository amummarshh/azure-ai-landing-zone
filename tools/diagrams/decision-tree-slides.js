// Generates the decision tree as three landscape images sized for 16:9 slides:
//   docs/media/decision-tree-1-design.svg, -2-configure.svg, -3-deploy.svg
// Run: node tools/diagrams/decision-tree-slides.js
const fs = require('fs'), path = require('path');
const C = {
  decision: { s: '#4453c4', f: '#eceefb' }, option: { s: '#8c95dc', f: '#ffffff' }, gate: { s: '#a65a0c', f: '#fbf1e3' },
  run: { s: '#0b7f72', f: '#e2f3f0' }, check: { s: '#2373b8', f: '#e7f0fa' }, file: { s: '#46536a', f: '#ffffff' },
};
const esc = s => String(s).replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;');
const isCode = t => !t.includes(' · ') && !t.includes('"') && /\.ps1|\.yaml|^config\/|^deployments\//.test(t);

function canvas(W, H) {
  const out = [];
  const k = {
    box(cx, y, w, h, kind, title, sub = [], opts = {}) {
      const x = cx - w / 2, c = C[kind];
      out.push(`<rect x="${x}" y="${y}" width="${w}" height="${h}" rx="${kind === 'option' ? 12 : 10}" fill="${c.f}" stroke="${c.s}" stroke-width="${kind === 'option' ? 2 : 2.5}"/>`);
      if (opts.tag) out.push(`<text x="${x + 14}" y="${y + 20}" class="tag" fill="${c.s}">${esc(opts.tag)}</text>`);
      const lines = [].concat(sub), th = 22, sh = 20, off = opts.tag ? 10 : 0, total = th + lines.length * sh, ty = y + off + (h - off - total) / 2 + 17;
      out.push(`<text x="${cx}" y="${ty}" text-anchor="middle" class="${isCode(title) ? 'tc' : 't'}">${esc(title)}</text>`);
      lines.forEach((l, i) => out.push(`<text x="${cx}" y="${ty + th + i * sh}" text-anchor="middle" class="${isCode(l) ? 'sc' : 's'}">${esc(l)}</text>`));
    },
    diamond(cx, cy, w, h, text) {
      const c = C.check;
      out.push(`<polygon points="${cx},${cy - h / 2} ${cx + w / 2},${cy} ${cx},${cy + h / 2} ${cx - w / 2},${cy}" fill="${c.f}" stroke="${c.s}" stroke-width="2.5"/>`);
      out.push(`<text x="${cx}" y="${cy + 6}" text-anchor="middle" class="t">${esc(text)}</text>`);
    },
    line(pts, o = {}) {
      out.push(`<path d="${pts.map((p, i) => (i ? 'L' : 'M') + p[0] + ' ' + p[1]).join(' ')}" fill="none" stroke="${o.color || '#6b778c'}" stroke-width="2.2" ${o.dash ? 'stroke-dasharray="7 5"' : ''} ${o.arrow === false ? '' : `marker-end="url(#${o.marker || 'a'})"`}/>`);
    },
    label(x, y, t, cls = 'lo', anchor = 'start') { out.push(`<text x="${x}" y="${y}" text-anchor="${anchor}" class="${cls}">${esc(t)}</text>`); },
    write(file, title) {
      const svg = `<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 ${W} ${H}" width="${W}" height="${H}" font-family="Segoe UI, IBM Plex Sans, system-ui, sans-serif">
<title>${esc(title)}</title>
<style>
.t{font:600 18px 'Segoe UI',sans-serif;fill:#17202e}.tc{font:600 17px Consolas,'Cascadia Mono',monospace;fill:#17202e}
.s{font:14.5px 'Segoe UI',sans-serif;fill:#46536a}.sc{font:14px Consolas,'Cascadia Mono',monospace;fill:#46536a}
.tag{font:700 12px 'Segoe UI',sans-serif;letter-spacing:1px}
.lo{font:italic 15px 'Segoe UI',sans-serif;fill:#a65a0c}.lr{font:600 15px 'Segoe UI',sans-serif;fill:#b3261e}.ly{font:600 15px 'Segoe UI',sans-serif;fill:#2e7d32}
</style>
<defs>
<marker id="a" viewBox="0 0 10 10" refX="9" refY="5" markerWidth="6" markerHeight="6" orient="auto-start-reverse"><path d="M0 0L10 5L0 10z" fill="#6b778c"/></marker>
<marker id="r" viewBox="0 0 10 10" refX="9" refY="5" markerWidth="6" markerHeight="6" orient="auto-start-reverse"><path d="M0 0L10 5L0 10z" fill="#b3261e"/></marker>
<marker id="o" viewBox="0 0 10 10" refX="9" refY="5" markerWidth="6" markerHeight="6" orient="auto-start-reverse"><path d="M0 0L10 5L0 10z" fill="#b5620f"/></marker>
</defs>
<rect width="${W}" height="${H}" fill="#ffffff"/>
${out.join('\n')}
</svg>
`;
      fs.writeFileSync(path.join(__dirname, '..', '..', 'docs', 'media', file), svg); console.log('wrote ' + file);
    },
  };
  return k;
}

// ---------------------------------------------------------------- 1: design
{ const k = canvas(1200, 610);
  k.box(600, 16, 460, 54, 'decision', 'Do you already have a hub network?');
  k.line([[600, 70], [600, 92], [200, 92], [200, 112]]); k.line([[600, 70], [600, 112]]); k.line([[600, 92], [1000, 92], [1000, 112]]);
  k.box(200, 112, 350, 84, 'option', 'new', ['we deploy hub VNet, firewall,', 'Bastion and private DNS']);
  k.box(600, 112, 350, 84, 'option', 'existing', ['your hub: we add peerings and', 'DNS links, never your firewall']);
  k.box(1000, 112, 350, 84, 'option', 'none', ['each spoke gets its own', 'firewall, Bastion and DNS']);
  k.line([[200, 196], [200, 218], [600, 218], [600, 240]]); k.line([[600, 196], [600, 240]]);
  k.box(600, 240, 460, 54, 'decision', 'Where does the AI Gateway run?');
  k.line([[1000, 196], [1000, 344]], { dash: true, color: '#b5620f', marker: 'o' }); k.label(1012, 262, 'only option'); k.label(1012, 282, 'without a hub');
  k.line([[600, 294], [600, 318], [200, 318], [200, 344]]); k.line([[600, 294], [600, 344]]); k.line([[600, 318], [975, 318], [975, 344]]);
  k.box(200, 344, 350, 84, 'option', 'hub (default)', ['one shared gateway in the hub', 'aliases chat-dev, chat-prod']);
  k.box(600, 344, 350, 84, 'option', 'dedicated', ['shared, own VNet and subscription', 'peered to the hub']);
  k.box(1000, 344, 350, 84, 'option', 'perEnvironment', ['one gateway in each spoke', 'aliases chat, embeddings']);
  k.line([[200, 428], [200, 470]]); k.line([[600, 428], [600, 470]]); k.line([[1000, 428], [1000, 470]]);
  k.box(600, 470, 1150, 120, 'decision', 'For each environment: dev · test · prod', ['spoke: new /21 or your existing VNet  ·  Log Analytics: new or your own workspace', 'optional: jumpbox · gateway connection · test aliases (dev only) · container registry · Container Apps', 'then: prerequisites and configuration (next slide)']);
  k.write('decision-tree-1-design.svg', 'Decision tree, part 1: design'); }

// ---------------------------------------------------------------- 2: prerequisites, configure and check
{ const k = canvas(1200, 600);
  k.box(600, 12, 1150, 96, 'gate', 'Prerequisites: accounts, tools, code and sign-in', ['Owner (or Contributor + RBAC Administrator) in every subscription · model quota · PowerShell, Azure CLI, Git', 'git clone the repository · az login --tenant <tenant-id>'], { tag: 'MUST BE IN PLACE' });
  k.line([[600, 108], [600, 130]]);
  k.box(600, 130, 460, 50, 'decision', 'How do you write the configuration?');
  k.line([[600, 180], [600, 198], [200, 198], [200, 214]]); k.line([[600, 180], [600, 214]]); k.line([[600, 198], [1000, 198], [1000, 214]]);
  k.box(200, 214, 350, 78, 'option', 'wizard', ['New-LandingZoneConfig.ps1 -Name <name>', 'answers questions, writes the file']);
  k.box(600, 214, 350, 78, 'option', 'full template', ['-FromTemplate example', 'every setting, commented, + env file']);
  k.box(1000, 214, 350, 78, 'option', 'example (-FromTemplate)', ['existing-hub · existing-spoke', 'dedicated-gateway · per-environment']);
  k.line([[200, 292], [200, 308], [1000, 308], [1000, 292]], { arrow: false }); k.line([[600, 292], [600, 322]]);
  k.box(600, 322, 560, 48, 'file', 'deployments/<name>/landing-zone.yaml', ['one folder per landing zone · git-ignored · never overwritten']);
  k.line([[600, 370], [600, 392], [205, 392], [205, 412]]);
  k.box(205, 412, 360, 96, 'run', 'Initialize-Prerequisites.ps1', ['prepare Azure: tools and resource', 'providers in the file\'s subscriptions']);
  k.line([[385, 460], [430, 460]]);
  k.box(610, 412, 360, 96, 'run', 'Test-LandingZoneConfig.ps1', ['the pre-check: validates the file', 'and Azure, changes nothing']);
  k.line([[790, 460], [858, 460]]);
  k.diamond(995, 460, 270, 110, 'Pre-check PASSED?');
  k.line([[995, 405], [995, 346], [860, 346]], { color: '#b3261e', marker: 'r' }); k.label(1008, 380, 'no (XX errors): fix the file', 'lr');
  k.line([[995, 515], [995, 570]]); k.label(1008, 560, 'yes: deploy (next slide)', 'ly');
  k.write('decision-tree-2-configure.svg', 'Decision tree, part 2: prerequisites, configure and check'); }

// ---------------------------------------------------------------- 3: deploy, validate, run
{ const k = canvas(1200, 650);
  k.box(170, 40, 290, 90, 'run', 'Deploy-LandingZone.ps1', ['-WhatIf', 'preview, changes nothing']);
  k.line([[315, 85], [355, 85]]);
  k.box(560, 40, 400, 90, 'run', 'Deploy-LandingZone.ps1', ['monitoring → connectivity → AI platform', '→ environments → insights → post-deploy']);
  k.line([[760, 85], [810, 85]]);
  k.diamond(950, 85, 280, 104, 'Every layer Succeeded?');
  k.line([[950, 33], [950, 14], [560, 14], [560, 38]], { color: '#b3261e', marker: 'r' }); k.label(965, 28, 'no: fix, deploy again', 'lr');
  k.line([[1090, 85], [1160, 85], [1160, 180], [170, 180], [170, 210]]); k.label(1100, 72, 'yes', 'ly');
  k.box(170, 210, 290, 96, 'gate', 'After deploying', ['deployments/<name>/ backed up', 'jumpbox password · app teams added'], { tag: 'MUST BE IN PLACE' });
  k.line([[315, 258], [355, 258]]);
  k.box(560, 213, 400, 90, 'run', 'Invoke-SmokeTest.ps1', ['-Environment <env>', 'identity · isolation · limits · failover · MCP']);
  k.line([[760, 258], [810, 258]]);
  k.diamond(950, 258, 260, 104, 'Tests passed?');
  k.line([[950, 310], [950, 336], [560, 336], [560, 305]], { color: '#b3261e', marker: 'r' }); k.label(735, 356, 'no: fix, run again', 'lr', 'middle');
  k.line([[1080, 258], [1160, 258], [1160, 398], [880, 398]]); k.label(1095, 245, 'yes', 'ly');
  k.box(600, 370, 560, 70, 'check', 'Evidence report: PDF · HTML · Markdown', ['keep it as the acceptance record']);
  k.line([[600, 440], [600, 478], [200, 478], [200, 500]]); k.line([[600, 478], [600, 500]]); k.line([[600, 478], [1000, 478], [1000, 500]]);
  k.box(200, 500, 350, 110, 'run', 'Monitor', ['dashboard · 3 workbooks · 8 alerts', 'Deploy-LandingZone.ps1 -Layer insights']);
  k.box(600, 500, 350, 110, 'run', 'Operate (day 2)', ['edit → pre-check → -WhatIf → deploy', 'then run the smoke tests again']);
  k.box(1000, 500, 350, 110, 'run', 'Delete', ['Remove-LandingZone.ps1 -Config <name>', 'with its own folder · -WhatIf first', 'type the workload name to confirm']);
  k.label(600, 638, '↺ every day 2 change goes back through the configuration', 'lo', 'middle');
  k.write('decision-tree-3-deploy.svg', 'Decision tree, part 3: deploy, validate and run'); }
