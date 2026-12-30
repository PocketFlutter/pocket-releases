import { readFile, readdir, realpath, stat, writeFile } from 'node:fs/promises';
import { basename, dirname, join, posix, resolve } from 'node:path';
import { pathToFileURL } from 'node:url';
import { parseArgs } from 'node:util';

const repository = 'https://github.com/PocketFlutter/pocket-releases';
const wikiUrl = repository + '/wiki';
const releaseUrl = repository + '/releases/tag/';
const requiredPages = [
  'Home', '_Sidebar', 'Install-and-First-App', 'Mini-App-Project',
  'Mini-App-Host', 'Mini-App-Storage',
];
const stableTag = /^(sdk|flutter-sdk)-v((?:0|[1-9]\d*)\.(?:0|[1-9]\d*)\.(?:0|[1-9]\d*))$/;

function compareVersion(left, right) {
  for (let index = 0; index < 3; index++) {
    const difference = left[index] - right[index];
    if (difference !== 0n) return difference > 0n ? -1 : 1;
  }
  return 0;
}

export function selectReleases(input, requireTag) {
  if (!Array.isArray(input)) throw new Error('Releases JSON must be an array or a paginated array of arrays');
  const groups = { sdk: new Map(), 'flutter-sdk': new Map() };
  for (const release of input.flat()) {
    if (!release || typeof release.tag_name !== 'string') {
      throw new Error('Invalid release record');
    }
    const match = stableTag.exec(release.tag_name);
    if (!match || release.draft !== false || release.prerelease !== false || !release.published_at) continue;
    const [, group, version] = match;
    groups[group].set(release.tag_name, {
      tag: release.tag_name,
      version,
      parts: version.split('.').map(BigInt),
      url: releaseUrl + release.tag_name,
    });
  }
  if (requireTag && !Object.values(groups).some((group) => group.has(requireTag))) {
    throw new Error('Required published stable release is missing: ' + requireTag);
  }
  const latest = (group) => {
    const [release] = [...groups[group].values()].sort((a, b) => compareVersion(a.parts, b.parts));
    if (!release) throw new Error('No published stable release for ' + group);
    return release;
  };
  return { web: latest('sdk'), flutter: latest('flutter-sdk') };
}

const webVersion = String.raw`(?:\*\*)?\d+\.\d+\.\d+(?:\*\*)?(?![\w.])`;
const webLabel = String.raw`(?:Pocket )?Web SDK`;
const flutterLabel = String.raw`(?:Pocket Flutter SDK|Flutter Open SDK)`;

// Only the documented current baseline sentences are updated. In particular,
// historical release notes, installer platform claims elsewhere, and source
// mirror evidence links are not release metadata.
const contextualPages = new Set([
  'Agent-Guide', 'API-and-Troubleshooting', 'Capabilities', 'Deployment-and-Updates',
  'Install-and-First-App', 'Mini-App-Host', 'Mini-App-Project', 'Mini-App-Storage',
  'Optimize-Existing-Projects', 'Performance-Loop', 'Project-and-Studio',
  'Runtime-and-Targets', 'SDK-Optimizations',
]);

function updateBaseline(page, line, { web, flutter }) {
  if (page === '_Sidebar' && /^### Web \d+\.\d+\.\d+ · Flutter \d+\.\d+\.\d+$/.test(line)) {
    return `### Web ${web.version} · Flutter ${flutter.version}`;
  }
  if (!contextualPages.has(page)) return line;
  const parts = line.split(/(`+`?[^`]*`+)/);
  return parts.map((part) => {
    if (part.startsWith('`')) return part;
    return part
      .replace(new RegExp(`(\\[(?:${webLabel}) )${webVersion}(\\]\\()${releaseUrl.replaceAll('.', '\\.')}sdk-v[\\d.]+\\)`, 'g'),
        (_, label, end) => label + web.version + end + web.url + ')')
      .replace(new RegExp(`(\\[(?:${flutterLabel}) )${webVersion}(\\]\\()${releaseUrl.replaceAll('.', '\\.')}flutter-sdk-v[\\d.]+\\)`, 'g'),
        (_, label, end) => label + flutter.version + end + flutter.url + ')')
      .replace(new RegExp(`(${webLabel} )(\\*\\*)?(\\d+\\.\\d+\\.\\d+)(?![\\w.])(\\*\\*)?`, 'g'),
        (_, label, before, _version, after) => label + (before ?? '') + web.version + (after ?? ''))
      .replace(new RegExp(`(${flutterLabel} )(\\*\\*)?(\\d+\\.\\d+\\.\\d+)(?![\\w.])(\\*\\*)?`, 'g'),
        (_, label, before, _version, after) => label + (before ?? '') + flutter.version + (after ?? ''));
  }).join('');
}

function releasePanel({ web, flutter }) {
  return [
    '## 当前稳定版本',
    '',
    `- Pocket Web SDK **${web.version}** · [下载与发布说明](${web.url})`,
    `- Flutter Open SDK **${flutter.version}** · [下载与发布说明](${flutter.url})`,
    '',
    '两条发行线独立发布。按目标端选择安装包和宿主依赖。',
  ].join('\n');
}

function formatHome(source, releases) {
  const heading = /^# [^\n]+\n/.exec(source);
  if (!heading) throw new Error('Home.md must start with a level-one heading');
  let rest = source.slice(heading[0].length);
  rest = rest.replace(/^\s*<!-- sdk-versions:start -->[\s\S]*?<!-- sdk-versions:end -->\s*/, '\n');
  rest = rest.replace(/^\s*开发和打包小程序使用 \[Pocket Web SDK [^\n]+\n/, '\n');
  rest = rest.replace(/当前基线是 \*\*Pocket Web SDK \d+\.\d+\.\d+\*\*。/g, '');
  rest = rest.replace(/^\[下载 SDK 与查看发布说明\]\([^\n]+\n/m, '');
  return heading[0] + '\n<!-- sdk-versions:start -->\n' + releasePanel(releases) +
    '\n<!-- sdk-versions:end -->\n\n' + rest.trimStart();
}

function rewriteTarget(target, page, pages, docs) {
  if (target.startsWith(wikiUrl + '/')) {
    const name = decodeURIComponent(target.slice(wikiUrl.length + 1).split(/[?#]/)[0]);
    if (name !== '_history' && !pages.has(name)) throw new Error(`${page}: unknown Wiki page ${name}`);
    return target;
  }
  if (/^(?:[a-z][a-z\d+.-]*:|\/|#)/i.test(target)) return target;
  const match = /^([^#?]+\.md)(#[^\s]*)?$/.exec(target);
  if (!match) throw new Error(`${page}: unsupported relative link ${target}`);
  const [, rawPath, fragment = ''] = match;
  const location = posix.normalize(posix.join('docs/manual', decodeURIComponent(rawPath)));
  if (posix.dirname(location) === 'docs/manual') {
    const name = basename(location, '.md');
    if (!pages.has(name)) throw new Error(`${page}: unknown Wiki page ${name}`);
    return wikiUrl + '/' + encodeURIComponent(name) + fragment;
  }
  if (posix.dirname(location) !== 'docs' || !docs.has(basename(location))) {
    throw new Error(`${page}: missing documentation target ${target}`);
  }
  return repository + '/blob/main/' + location + fragment;
}

function renderPage(source, page, pages, docs, releases) {
  if (page === 'Home') source = formatHome(source, releases);
  let fence;
  return source.split(/\r?\n/).map((line) => {
    const marker = /^ {0,3}(`{3,}|~{3,})(.*)$/.exec(line);
    const inCode = fence !== undefined;
    if (marker) {
      const [, marks, tail] = marker;
      if (!fence) fence = marks;
      else if (marks[0] === fence[0] && marks.length >= fence.length && !tail.trim()) fence = undefined;
    }
    const installer = page === 'Install-and-First-App' && /^curl .*\/scripts\/install_studio\.mjs \| node .* --version=\d+\.\d+\.\d+$/.test(line);
    if (installer) return line.replace(/--version=\d+\.\d+\.\d+$/, '--version=' + releases.web.version);
    if (inCode && ['Install-and-First-App', 'LAN-Remote-Log', 'Mini-App-Host'].includes(page) &&
        /^\s+ref: sdk-v\d+\.\d+\.\d+\s*$/.test(line)) {
      return line.replace(/sdk-v\d+\.\d+\.\d+/, 'sdk-v' + releases.flutter.version);
    }
    if (marker || inCode) return line;
    if (page === 'Mini-App-Host' || page === 'Deployment-and-Updates') {
      line = line.replace(/(同一 Git 仓库和 |公共 Git 镜像的 )`sdk-v\d+\.\d+\.\d+`/g,
        (_, prefix) => prefix + '`sdk-v' + releases.flutter.version + '`');
    }
    if (page === 'Install-and-First-App') {
      line = line.replace(/\[\d+\.\d+\.\d+ 下载与说明\]\(https:\/\/github\.com\/PocketFlutter\/pocket-releases\/releases\/tag\/sdk-v[\d.]+\)/g,
        `[${releases.web.version} 下载与说明](${releases.web.url})`);
      line = line.replace(/pocket-flutter-open-sdk-\d+\.\d+\.\d+\.tar\.gz/g,
        `pocket-flutter-open-sdk-${releases.flutter.version}.tar.gz`);
    }
    if (page === 'Mini-App-Project') {
      line = line.replace(/Pocket SDK \d+\.\d+\.\d+ 的 Guest 构建和模板/, `Pocket SDK ${releases.web.version} 的 Guest 构建和模板`);
    }
    if (page === 'Deployment-and-Updates') {
      line = line.replace(/在已安装的 \d+\.\d+\.\d+ Web SDK 根目录/, `在已安装的 ${releases.web.version} Web SDK 根目录`);
    }
    return updateBaseline(page, line, releases).replace(
      /(`+)([^\n]*?)\1|(!?\[[^\]\n]+\]\()(<[^>]+>|[^\s)]+)([ \t]+(?:"[^"]*"|'[^']*'))?\)|(^ {0,3}\[[^\]]+\]:[ \t]*)(<[^>]+>|\S+)/g,
      (whole, code, _text, opener, target, title, definition, reference) => {
        if (code) return whole;
        const raw = target ?? reference;
        const wrapped = raw.startsWith('<');
        const href = rewriteTarget(wrapped ? raw.slice(1, -1) : raw, page, pages, docs);
        const formatted = wrapped ? '<' + href + '>' : href;
        return definition ? definition + formatted : opener + formatted + (title ?? '') + ')';
      },
    );
  }).join('\n');
}

export async function renderWiki({ manual, wiki, releases, requireTag }) {
  if (await realpath(manual) === await realpath(wiki)) {
    throw new Error('--manual and --wiki must be different directories');
  }
  const [inputs, existing, docs, data] = await Promise.all([
    readdir(manual, { withFileTypes: true }),
    readdir(wiki, { withFileTypes: true }),
    readdir(dirname(resolve(manual))),
    readFile(releases, 'utf8'),
  ]);
  const selected = selectReleases(JSON.parse(data), requireTag);
  const files = inputs.filter((entry) => entry.isFile() && entry.name.endsWith('.md')).map((entry) => entry.name).sort();
  const managed = new Set(files.map((file) => basename(file, '.md')));
  for (const page of requiredPages) {
    if (!managed.has(page)) throw new Error('Missing required manual page: ' + page + '.md');
  }
  for (const entry of existing) {
    if (files.includes(entry.name) && !entry.isFile()) {
      throw new Error('Wiki output is not a regular file: ' + entry.name);
    }
  }
  const pages = new Set([...managed, ...existing.filter((entry) => entry.isFile() && entry.name.endsWith('.md'))
    .map((entry) => basename(entry.name, '.md'))]);
  const outputs = await Promise.all(files.map(async (file) => {
    const source = await readFile(join(manual, file), 'utf8');
    if (!source.trim()) throw new Error('Empty manual page: ' + file);
    return [file, renderPage(source, basename(file, '.md'), pages, new Set(docs), selected)];
  }));
  for (const [file, content] of outputs) {
    await writeFile(join(wiki, file), content);
  }
  return selected;
}

async function main() {
  const { values } = parseArgs({
    options: {
      manual: { type: 'string' },
      wiki: { type: 'string' },
      releases: { type: 'string' },
      'require-tag': { type: 'string' },
    },
  });
  if (!values.manual || !values.wiki || !values.releases) {
    throw new Error('Usage: render-sdk-wiki.mjs --manual <dir> --wiki <dir> --releases <json> [--require-tag <tag>]');
  }
  if (!(await stat(join(values.wiki, '.git'))).isDirectory()) {
    throw new Error('--wiki must be a cloned Wiki working directory');
  }
  const { web, flutter } = await renderWiki({ ...values, requireTag: values['require-tag'] });
  process.stdout.write(`Rendered Wiki for ${web.tag} and ${flutter.tag}\n`);
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  main().catch((error) => {
    process.stderr.write(error.message + '\n');
    process.exitCode = 1;
  });
}
