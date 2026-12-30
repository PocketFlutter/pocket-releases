import assert from 'node:assert/strict';
import { mkdtemp, mkdir, readFile, writeFile, rm, symlink } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import test from 'node:test';
import { renderWiki, selectReleases } from './render-sdk-wiki.mjs';

const repo = 'https://github.com/PocketFlutter/pocket-releases';
const release = (tag_name, overrides = {}) => ({
  tag_name, draft: false, prerelease: false, published_at: '2026-12-30T00:00:00Z', ...overrides,
});
const records = [[
  release('sdk-v0.2.9'), release('flutter-sdk-v1.0.2'),
  release('sdk-v1.0.0', { prerelease: true }), release('sdk-v10.0.0', { draft: true }),
], [
  release('sdk-v0.2.10'), release('flutter-sdk-v1.1.0'),
  release('sdk-v2.0.0-beta'), release('sdk-v2.0.0+build'),
  release('sdk-v02.0.0'), release('flutter-sdk-v2.0.0', { published_at: null }),
]];

test('selects the highest published stable release for each tag family', () => {
  const selected = selectReleases(records, 'sdk-v0.2.9');
  assert.equal(selected.web.tag, 'sdk-v0.2.10');
  assert.equal(selected.flutter.tag, 'flutter-sdk-v1.1.0');
  assert.equal(selectReleases(records.flat()).web.tag, selected.web.tag);
});

test('rejects missing release families and unavailable triggering tags', () => {
  assert.throws(() => selectReleases(records, 'sdk-v10.0.0'), /Required published stable release/);
  assert.throws(() => selectReleases([release('sdk-v1.0.0')]), /flutter-sdk/);
  assert.throws(() => selectReleases({}), /Releases JSON/);
});

async function fixture(context) {
  const root = await mkdtemp(join(tmpdir(), 'pocket-render-wiki-'));
  context.after(() => rm(root, { recursive: true, force: true }));
  const manual = join(root, 'docs', 'manual');
  const wiki = join(root, 'wiki');
  const releases = join(root, 'releases.json');
  await mkdir(manual, { recursive: true });
  await mkdir(wiki);
  await writeFile(releases, JSON.stringify(records));
  const source = {
    'Home.md': `# Manual\n\n[Host](Mini-App-Host.md)\n\n[Private notes](Extra.md)\n\n[History](${repo}/wiki/_history)\n`,
    '_Sidebar.md': '### Web 0.1.49 · Flutter 0.1.54\n\n[Host](Mini-App-Host.md)\n',
    'Mini-App-Project.md': '# Project\n\nPocket Web SDK 0.1.49\n',
    'Mini-App-Host.md': '# Host\n\n适用于 Pocket Flutter SDK **0.1.54**。\n\n[API](../FLUTTER_API.md#example)\n',
    'Mini-App-Storage.md': '# Storage\n\nFlutter Open SDK 0.1.54 [源码](https://github.com/PocketFlutter/pocket-open-sdk/blob/sdk-v0.1.54/file)\n',
    'Install-and-First-App.md': [
      '# Install', '',
      `[0.1.49 下载与说明](${repo}/releases/tag/sdk-v0.1.49)`,
      '```sh',
      'curl -fsSL https://raw.githubusercontent.com/PocketFlutter/pocket-releases/main/scripts/install_studio.mjs | node --input-type=module - --version=0.1.49',
      '```', '```yaml', '      ref: sdk-v0.1.54', '```',
      '`pocket-flutter-open-sdk-0.1.54.tar.gz`', '',
    ].join('\n'),
    'SDK-Optimizations.md': [
      '# Optimizations', '',
      `[Web SDK 0.1.49](${repo}/releases/tag/sdk-v0.1.49)`,
      `[0.1.49 发布说明](${repo}/releases/tag/sdk-v0.1.49)`,
      '`[literal](Missing.md)`', '```', '[literal](Missing.md)', '```', '',
    ].join('\n'),
  };
  for (const [name, body] of Object.entries(source)) await writeFile(join(manual, name), body);
  await writeFile(join(root, 'docs', 'FLUTTER_API.md'), '# API\n');
  await writeFile(join(wiki, 'Extra.md'), 'private notes\n');
  return { manual, wiki, releases, source };
}

test('renders one version per family, preserves evidence and user pages, and is deterministic', async (context) => {
  const paths = await fixture(context);
  const output = (name) => readFile(join(paths.wiki, name + '.md'), 'utf8');
  await renderWiki(paths);
  const home = await output('Home');
  assert.ok(home.includes(repo + '/releases/tag/sdk-v0.2.10'));
  assert.ok(home.includes(repo + '/releases/tag/flutter-sdk-v1.1.0'));
  assert.ok(home.includes(repo + '/wiki/Mini-App-Host'));
  assert.ok(home.includes(repo + '/wiki/Extra'));
  const host = await output('Mini-App-Host');
  assert.ok(host.includes('Pocket Flutter SDK **1.1.0**'));
  assert.ok(host.includes(repo + '/blob/main/docs/FLUTTER_API.md#example'));
  assert.ok((await output('Mini-App-Storage')).includes('pocket-open-sdk/blob/sdk-v0.1.54/file'));
  const installation = await output('Install-and-First-App');
  assert.ok(installation.includes('--version=0.2.10'));
  assert.ok(installation.includes('ref: sdk-v1.1.0'));
  assert.ok(installation.includes('pocket-flutter-open-sdk-1.1.0.tar.gz'));
  const optimization = await output('SDK-Optimizations');
  assert.ok(optimization.includes(`[Web SDK 0.2.10](${repo}/releases/tag/sdk-v0.2.10)`));
  assert.ok(optimization.includes(`[0.1.49 发布说明](${repo}/releases/tag/sdk-v0.1.49)`));
  assert.ok(optimization.includes('`[literal](Missing.md)`'));
  assert.equal(await output('Extra'), 'private notes\n');
  assert.equal(await readFile(join(paths.manual, 'Home.md'), 'utf8'), paths.source['Home.md']);
  await renderWiki(paths);
  assert.equal(await output('Home'), home);
});

test('validates required pages and link targets before writing', async (context) => {
  const paths = await fixture(context);
  await writeFile(join(paths.manual, 'Home.md'), '# Manual\n\n[missing](Missing.md)\n');
  await assert.rejects(renderWiki(paths), /unknown Wiki page Missing/);
  await assert.rejects(readFile(join(paths.wiki, 'Home.md')), { code: 'ENOENT' });
  await rm(join(paths.manual, 'Mini-App-Storage.md'));
  await assert.rejects(renderWiki(paths), /Missing required manual page: Mini-App-Storage/);
});

test('rejects symlinks at managed output paths', async (context) => {
  const paths = await fixture(context);
  const target = join(paths.manual, 'Home.md');
  await symlink(target, join(paths.wiki, 'Home.md'));
  await assert.rejects(renderWiki(paths), /Wiki output is not a regular file: Home.md/);
  assert.equal(await readFile(target, 'utf8'), paths.source['Home.md']);
});
