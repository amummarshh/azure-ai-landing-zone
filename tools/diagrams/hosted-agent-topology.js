// Generates docs/media/hosted-agent-topology.svg: where every piece of the Foundry hosted agent scenario lives, and the
// two paths through them: deploying from your laptop (orange) and a chat at run time (blue).
// Run: node tools/diagrams/hosted-agent-topology.js
const fs = require('fs'), path = require('path');
const W = 1200, H = 900;
const C = {
  deploy: '#b5620f', run: '#2357a8', grey: '#6b778c',
  boxS: '#46536a', boxF: '#ffffff', hub: '#eef2f8', spoke: '#eef6f2', arm: '#f6f2ec', ext: '#f4f4f6',
};
const out = [];
const esc = s => String(s).replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;');
const text = (x, y, t, cls = 's', anchor = 'start') => out.push(`<text x="${x}" y="${y}" text-anchor="${anchor}" class="${cls}">${esc(t)}</text>`);

function zone(x, y, w, h, fill, title, sub) {
  out.push(`<rect x="${x}" y="${y}" width="${w}" height="${h}" rx="14" fill="${fill}" stroke="#c9d1dc" stroke-width="1.2"/>`);
  text(x + 16, y + 24, title, 'z');
  if (sub) text(x + 16 + title.length * 8.2 + 10, y + 24, sub, 'zs');
}
function box(x, y, w, h, title, lines = [], opts = {}) {
  out.push(`<rect x="${x}" y="${y}" width="${w}" height="${h}" rx="9" fill="${opts.fill || C.boxF}" stroke="${opts.stroke || C.boxS}" stroke-width="${opts.sw || 1.6}"${opts.dash ? ' stroke-dasharray="5 4"' : ''}/>`);
  const total = 18 + lines.length * 16, ty = y + (h - total) / 2 + 14;
  text(x + w / 2, ty, title, 't', 'middle');
  lines.forEach((l, i) => text(x + w / 2, ty + 18 + i * 16, l, 's', 'middle'));
}
function arrow(pts, color, opts = {}) {
  const d = pts.map((p, i) => (i ? 'L' : 'M') + p[0] + ' ' + p[1]).join(' ');
  out.push(`<path d="${d}" fill="none" stroke="${color}" stroke-width="2.2"${opts.dash ? ' stroke-dasharray="7 5"' : ''} marker-end="url(#${color === C.deploy ? 'md' : color === C.run ? 'mr' : 'mg'})"/>`);
}
function step(x, y, n, color) {
  out.push(`<circle cx="${x}" cy="${y}" r="11" fill="${color}"/>`);
  text(x, y + 4.5, n, 'n', 'middle');
}

// ---- header and legend ------------------------------------------------------------------------------------------
text(30, 40, 'Foundry hosted agent: topology and paths', 'h');
text(30, 63, 'Everything private except the AI Gateway endpoint (Entra ID only). Your laptop never reaches the private network: Azure APIs do the work.', 's');
out.push(`<line x1="760" y1="36" x2="800" y2="36" stroke="${C.deploy}" stroke-width="2.4"/>`); text(808, 40, 'Deploy (from your laptop)', 's');
out.push(`<line x1="980" y1="36" x2="1020" y2="36" stroke="${C.run}" stroke-width="2.4"/>`); text(1028, 40, 'Chat (run time)', 's');

// ---- your laptop ------------------------------------------------------------------------------------------------
box(30, 130, 170, 104, 'Your laptop', ['az login', 'Deploy-HostedAgent.ps1', 'Test-HostedAgent.ps1'], { fill: '#fff8ef', stroke: C.deploy, sw: 2 });

// ---- Azure Resource Manager -------------------------------------------------------------------------------------
zone(240, 105, 930, 150, C.arm, 'Azure management API', '(public, Entra ID; no network access needed)');
box(260, 145, 270, 92, 'ACR build service', ['ACR Tasks: az acr build, acr purge', 'runs in Azure, pushes the image']);
box(560, 145, 270, 92, 'Run Command', ['az vm run-command invoke', 'runs the Foundry calls on the jumpbox']);
box(860, 145, 290, 92, 'Role assignments', ['agent identity: AI Gateway Models User', '(chat-prod) and Tools User (learn)']);

// ---- hub --------------------------------------------------------------------------------------------------------
zone(240, 285, 930, 165, C.hub, 'Hub VNet', '(rg-<workload>-hub-<region>)');
box(260, 325, 200, 100, 'Azure Bastion', ['you reach the jumpbox', 'from the Azure portal']);
box(490, 325, 220, 100, 'Azure Firewall', ['all spoke egress', 'logged (AZFW tables)']);
box(740, 320, 410, 110, 'AI Gateway', ['alias chat-prod: limits, content safety, failover', 'MCP server learn: 30 req/min, blocked tools', 'Entra ID token per caller · OpenTelemetry'], { stroke: C.run, sw: 2.2 });

// ---- spoke ------------------------------------------------------------------------------------------------------
zone(240, 480, 930, 290, C.spoke, 'Prod spoke VNet', '');
box(260, 520, 210, 96, 'Jumpbox', ['Edge for the web chat', 'Run Command target']);
box(260, 650, 210, 96, 'Agent web chat', ['ailz-hosted-agent-chat', 'Container App, workload identity']);
box(500, 520, 300, 96, 'Private endpoints', ['Foundry agents project (agent2)', 'Foundry models · container registry']);
box(500, 650, 300, 96, 'Hosted agent session', ['your container, started by Foundry', 'agent subnet · agent identity'], { stroke: C.run, sw: 2.2 });
box(860, 650, 290, 96, 'Container registry', ['private (opened to the build service', 'only during a build)']);
box(860, 520, 290, 96, 'Foundry', ['agents project: versions, sessions', 'models account: gpt-5-mini']);

// ---- outside ----------------------------------------------------------------------------------------------------
zone(240, 800, 450, 80, C.ext, 'Monitoring', '');
text(256, 852, 'App Insights + Log Analytics → dashboard "AI Landing Zone - Monitoring"', 's');
zone(720, 800, 450, 80, C.ext, 'Internet', '');
text(736, 852, 'Microsoft Learn (learn.microsoft.com/api/mcp), via the gateway', 's');

// ---- deploy path (orange) ---------------------------------------------------------------------------------------
arrow([[200, 160], [258, 160]], C.deploy); step(229, 150, '1', C.deploy);                       // build
arrow([[395, 237], [395, 268], [1160, 268], [1160, 698], [1152, 698]], C.deploy, { dash: true }); step(880, 268, '2', C.deploy); // push (outside the gateway box)
arrow([[200, 200], [230, 200], [230, 255], [600, 255], [600, 237]], C.deploy);                // run command (via ARM)
step(560, 255, '3', C.deploy);
arrow([[725, 237], [725, 463], [488, 463], [488, 545], [472, 545]], C.deploy, { dash: true }); // ARM -> jumpbox (between firewall and gateway)
arrow([[470, 570], [498, 570]], C.deploy); step(484, 588, '4', C.deploy);                       // jumpbox -> private endpoint (create version)
arrow([[860, 698], [842, 698], [842, 598], [802, 598]], C.deploy, { dash: true }); step(842, 655, '5', C.deploy);        // Foundry pulls image (via PE)
arrow([[200, 222], [215, 222], [215, 96], [1005, 96], [1005, 143]], C.deploy); step(1005, 96, '6', C.deploy); // roles (above the zone title)

// ---- chat path (blue) -------------------------------------------------------------------------------------------
arrow([[365, 425], [365, 518]], C.run); step(380, 470, 'A', C.run);                               // bastion -> jumpbox
arrow([[365, 616], [365, 648]], C.run); step(381, 632, 'B', C.run);                               // jumpbox edge -> web chat
arrow([[470, 698], [485, 698], [485, 605], [498, 605]], C.run); step(485, 650, 'C', C.run);       // web chat -> project PE
arrow([[650, 616], [650, 648]], C.run); step(666, 632, 'D', C.run);                               // project -> session
arrow([[800, 690], [815, 690], [815, 470], [600, 470], [600, 427]], C.run); step(815, 560, 'E', C.run); // session -> firewall -> gateway
arrow([[710, 375], [738, 375]], C.run, { dash: true });
arrow([[1100, 430], [1100, 518]], C.run); step(1116, 470, 'F', C.run);                            // gateway -> models (PE)
arrow([[1150, 380], [1180, 380], [1180, 840], [1172, 840]], C.run, { dash: true }); step(1180, 600, 'G', C.run); // gateway -> Learn
arrow([[760, 430], [760, 455], [210, 455], [210, 840], [238, 840]], C.grey, { dash: true });        // telemetry
text(214, 790, 'telemetry', 'zs');

// ---- key ----------------------------------------------------------------------------------------------------------
const keyY = H - 4;
out.unshift(`<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 ${W} ${H + 400}" width="${W}" height="${H + 400}" font-family="Segoe UI, IBM Plex Sans, system-ui, sans-serif">
<style>
.h{font-size:21px;font-weight:600;fill:#1b1f24}.t{font-size:14px;font-weight:600;fill:#1b1f24}.s{font-size:12.5px;fill:#3d4653}
.z{font-size:14px;font-weight:600;fill:#2b3440}.zs{font-size:12px;fill:#6b778c}.n{font-size:12px;font-weight:700;fill:#ffffff}
.k{font-size:13px;fill:#2b3440}.kb{font-size:13px;font-weight:600;fill:#2b3440}
</style>
<defs>
<marker id="md" viewBox="0 0 10 10" refX="9" refY="5" markerWidth="7" markerHeight="7" orient="auto-start-reverse"><path d="M0 0L10 5L0 10z" fill="${C.deploy}"/></marker>
<marker id="mr" viewBox="0 0 10 10" refX="9" refY="5" markerWidth="7" markerHeight="7" orient="auto-start-reverse"><path d="M0 0L10 5L0 10z" fill="${C.run}"/></marker>
<marker id="mg" viewBox="0 0 10 10" refX="9" refY="5" markerWidth="7" markerHeight="7" orient="auto-start-reverse"><path d="M0 0L10 5L0 10z" fill="${C.grey}"/></marker>
</defs>
<rect width="${W}" height="${H + 400}" fill="#ffffff"/>`);
const key = [
  ['Deploy', C.deploy, [
    '1  Your laptop asks Azure to build the images: the agent and its web chat (ACR build service).',
    '2  The builds push them to the private registry, opened to the build service once, then closed (old images pruned).',
    '3  Your laptop sends the Foundry calls to the jumpbox through Run Command (Azure API, no Bastion, no sign-in).',
    '4  The jumpbox creates the agent version through the project\'s private endpoint.',
    '5  Foundry pulls the image from the registry (project identity, AcrPull).',
    '6  Your laptop gives the agent\'s identity its gateway roles (Models User on chat-prod, Tools User on learn), then deploys its web chat.']],
  ['Chat', C.run, [
    'A  You reach the jumpbox through Bastion and open the web chat in Edge.',
    'B  The agent web chat (a Container App deployed and removed with the agent) receives your message.',
    'C  It calls the hosted agent through the project\'s private endpoint (workload identity).',
    'D  Foundry runs the agent in a session (your container).',
    'E  The agent calls the AI Gateway (through the hub firewall) with its own Entra token.',
    'F  chat-prod: the gateway calls the model through its private endpoint.  G  learn: the gateway calls Microsoft Learn (search, read).']],
];
key.forEach(([title, color, lines], c) => {
  const x = 30, y = keyY + 20 + c * 190;
  out.push(`<rect x="${x}" y="${y}" width="1140" height="176" rx="12" fill="#fafbfc" stroke="${color}" stroke-width="1.4"/>`);
  text(x + 16, y + 26, title, 'kb');
  lines.forEach((l, i) => text(x + 16, y + 50 + i * 21, l, 'k'));
});
out.push('</svg>');
const file = path.join(__dirname, '../../docs/media/hosted-agent-topology.svg');
fs.writeFileSync(file, out.join('\n'));
console.log('Wrote ' + file);
