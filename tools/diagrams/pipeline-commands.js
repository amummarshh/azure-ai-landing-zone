// Generates the two command diagrams of docs/11-azure-pipelines.md: every step in order, with the exact command or click.
//   docs/media/pipeline-commands-first.svg   the first time, Steps 1 to 14
//   docs/media/pipeline-commands-later.svg   later: change settings, get updates, delete
// The commands must be the same as in the guide: change both together.
// Run: node tools/diagrams/pipeline-commands.js
const fs = require('fs'), path = require('path');
const W = 1200, LX = 20, PX = 340, PW = 840, LINE = 21;
const WHERE = {
  ps: ['PowerShell 7', '#2357a8', '#e8eefb'], wps: ['Windows PowerShell', '#2357a8', '#e8eefb'], web: ['Browser', '#6a3fa0', '#f1eafa'],
  both: ['Browser, then PowerShell 7', '#6a3fa0', '#f1eafa'], ok: ['Browser: you approve', '#b5620f', '#fdf0e1'],
};
const esc = s => String(s).replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;');

// A line starting with "> " is a command, "+ " continues the command above, anything else is what to click or know.
function draw(file, title, sub, label, phases) {
  const out = [];
  const text = (x, y, t, cls, anchor = 'start') => out.push(`<text x="${x}" y="${y}" text-anchor="${anchor}" class="${cls}" xml:space="preserve">${esc(t)}</text>`);
  text(30, 42, title, 'h');
  text(30, 68, sub, 's');
  let y = 92;
  phases.forEach(([name, color, steps], pi) => {
    out.push(`<rect x="${LX}" y="${y}" width="${W - 2 * LX}" height="36" rx="8" fill="${color}"/>`);
    text(LX + 16, y + 24, name, 'ph');
    y += 50;
    steps.forEach(([n, t, where, lines], i) => {
      const h = Math.max(62, lines.length * LINE + 20);
      const last = i === steps.length - 1;
      if (!last) out.push(`<path d="M50 ${y + 44}L50 ${y + h + 14}" stroke="${color}" stroke-width="2.4" marker-end="url(#a${pi})"/>`);
      out.push(`<circle cx="50" cy="${y + 24}" r="17" fill="${color}"/>`);
      text(50, y + 29.5, n, 'n', 'middle');
      text(80, y + 22, t, 't');
      const [wn, wc, wf] = WHERE[where], ww = wn.length * 6.7 + 18;
      out.push(`<rect x="80" y="${y + 32}" width="${ww}" height="22" rx="11" fill="${wf}" stroke="${wc}" stroke-width="1"/>`);
      out.push(`<text x="${80 + ww / 2}" y="${y + 47}" text-anchor="middle" class="w" fill="${wc}">${wn}</text>`);
      out.push(`<rect x="${PX}" y="${y}" width="${PW}" height="${h}" rx="8" fill="#f7f9fc" stroke="#c9d1dc" stroke-width="1.2"/>`);
      lines.forEach((l, k) => {
        const ly = y + (h - lines.length * LINE) / 2 + 15 + k * LINE;
        if (/^[>+] /.test(l)) text(PX + 16 + (l[0] === '+' ? 24 : 0), ly, l.slice(2), 'c'); else text(PX + 16, ly, l, 'k');
      });
      y += h + 18;
    });
    y += 8;
  });
  const H = y + 4;
  const markers = phases.map((p, i) => `<marker id="a${i}" viewBox="0 0 10 10" refX="9" refY="5" markerWidth="6" markerHeight="6" orient="auto"><path d="M0 0L10 5L0 10z" fill="${p[1]}"/></marker>`).join('');
  const svg = `<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 ${W} ${H}" width="${W}" height="${H}" role="img" aria-label="${label}" font-family="Segoe UI, IBM Plex Sans, system-ui, sans-serif">
<style>
.h{font-size:23px;font-weight:600;fill:#1b1f24}.s{font-size:14px;fill:#3d4653}.ph{font-size:16px;font-weight:600;fill:#ffffff}
.t{font-size:15px;font-weight:600;fill:#1b1f24}.k{font-size:14px;fill:#2b3440}.w{font-size:12px;font-weight:600}.n{font-size:14.5px;font-weight:700;fill:#ffffff}
.c{font-size:13.2px;font-weight:600;fill:#0b3d78;font-family:Consolas,Menlo,monospace}
</style>
<defs>${markers}</defs>
<rect width="${W}" height="${H}" fill="#ffffff"/>
${out.join('\n')}
</svg>
`;
  const f = path.join(__dirname, '../../docs/media', file);
  fs.writeFileSync(f, svg);
  console.log(`Wrote ${f} (${W}x${H})`);
}

const BLUE = '#2357a8', GREEN = '#2b7a4b', GREY = '#46536a', RED = '#a3262a';
const hint = 'Blue text is a command. Replace <name>, <you>, <repository> and <organization> with your own values, without the brackets.';

draw('pipeline-commands-first.svg', 'The first time: every step and command', hint, 'The first deployment with Azure Pipelines: every step with its exact command', [
  ['Part 1. Prepare your machine and your landing zone file', GREY, [
    ['1', 'Make your private copy', 'web', ['GitHub › + › Import repository. Choose Private. Source URL:', '> https://github.com/amummarshh/azure-ai-landing-zone.git']],
    ['2', 'Install the tools', 'wps', ['> winget install --id Microsoft.PowerShell -e', '> winget install --id Git.Git -e', '> winget install --id Microsoft.AzureCLI -e']],
    ['3', 'Get the files, sign in', 'ps', ['> mkdir C:\\work; cd C:\\work', '> git clone https://github.com/<you>/<repository>.git', '> cd <repository>', '> ./scripts/Initialize-Prerequisites.ps1 -ToolsOnly', '> az login']],
    ['4', 'Create your settings, check', 'ps', ['> ./scripts/New-LandingZoneConfig.ps1 -Name <name>', '> ./scripts/Test-LandingZoneConfig.ps1 -Config <name> -SkipAzureChecks']],
  ]],
  ['Part 2. Set up Azure DevOps (once)', BLUE, [
    ['5', 'Create the organization', 'web', ['Create new organization, with the account you use for Azure:', '> https://aex.dev.azure.com/me']],
    ['6', 'Check there is a machine', 'web', ['Microsoft-hosted must show at least 1 parallel job, free or paid:', '> https://dev.azure.com/<organization>/_settings/buildqueue']],
    ['7', "Create the pipeline's identity", 'ps', ['> $app = az ad app create --display-name ailz-pipeline --query appId -o tsv; az ad sp create --id $app', '+ --query id -o tsv', 'One command, on one line. Keep this window open until Step 9.']],
    ['8', 'Create a GitHub token', 'both', ['GitHub › Settings › Developer settings › Tokens (classic). Tick repo and admin:repo_hook. Then:', "> $gh = Read-Host -AsSecureString 'GitHub token'"]],
    ['9', 'Run the setup', 'ps', ['> ./scripts/optional/Initialize-AzureDevOps.ps1 -Config <name>', '+ -OrganizationUrl https://dev.azure.com/<organization> -GitHubRepository <you>/<repository>', '+ -PipelineClientId $app -GitHubToken $gh -GrantAccess', 'One command, on one line. Creates the project, the approvals and the three pipelines.']],
    ['10', 'Check what it created', 'web', ['Pipelines, Environments and Library:', '> https://dev.azure.com/<organization>/ai-landing-zone']],
  ]],
  ['Part 3. Send your settings to your private repository', GREY, [
    ['11', 'Commit and push', 'ps', ['> git add -f deployments/<name>/landing-zone.yaml', '> git commit -m "Landing zone <name>"', '> git push', 'Only the .yaml. Never add the landing-zone.env.']],
  ]],
  ['Part 4. Deploy', GREEN, [
    ['12', 'Preview', 'web', ['Pipelines › ailz-deploy › Run pipeline', 'Deployment: <name>     Environments: the ones your file enables     Stop after the preview: ticked', 'No landing zone resources are created.']],
    ['13', 'Deploy', 'ok', ['Run pipeline again with the same values, Stop after the preview: not ticked', 'Review › Approve before the shared layers, then before each environment except dev.']],
    ['14', 'Read the results', 'web', ["On the run's page: Tests (the smoke tests), and Summary › Related (the reports)."]],
  ]],
]);

draw('pipeline-commands-later.svg', 'Later: change, update, delete', hint + ' PowerShell: in your repository\'s folder.', 'Changing settings, getting updates and deleting with Azure Pipelines: every step with its exact command', [
  ['Change your settings', GREEN, [
    ['1', 'Edit your file', 'ps', ['> notepad deployments\\<name>\\landing-zone.yaml']],
    ['2', 'Commit and push', 'ps', ['> git commit -m "Change settings" deployments/<name>/landing-zone.yaml', '> git push']],
    ['3', 'Preview', 'web', ['Pipelines › ailz-deploy › Run pipeline     Deployment: <name>     Stop after the preview: ticked']],
    ['4', 'Deploy', 'ok', ['Run pipeline again, Stop after the preview: not ticked. Then Review › Approve.']],
  ]],
  ['Get updates from the original repository', BLUE, [
    ['1', 'Download them', 'ps', ['> git pull --no-rebase --no-edit https://github.com/amummarshh/azure-ai-landing-zone.git main', 'It says CONFLICT? Run these two commands, then go on:', '> git merge --abort', '> git pull --no-rebase --no-edit -X theirs https://github.com/amummarshh/azure-ai-landing-zone.git main']],
    ['2', 'Send them to your repository', 'ps', ['> git push']],
    ['3', 'Deploy, only if needed', 'web', ['Only if the update changes the Azure resources (infra/): run ailz-deploy, preview first.']],
  ]],
  ['Delete', RED, [
    ['1', 'Start it', 'web', ['Pipelines › ailz-teardown › Run pipeline', 'Deployment: <name>     Type the workload name: the workload value in your landing-zone.yaml']],
    ['2', 'Choose what to delete', 'web', ['The whole landing zone:     What to delete: everything          The environment to delete: none', 'One environment:     What to delete: one environment     The environment to delete: its name, such as dev', 'One environment keeps the hub, firewall, Bastion, AI Gateway and dashboard, and their cost.']],
    ['3', 'Read the list, approve', 'ok', ['Open the Check stage and read what would be deleted. Then Review › Approve.', "Nothing is deleted before you approve. After that it can't be undone."]],
  ]],
]);
