// 打包兩種寫法並比大小。用法：npm ci && node build.mjs
import { build } from 'esbuild';
import { gzipSync } from 'node:zlib';
import { mkdirSync, writeFileSync } from 'node:fs';
mkdirSync('dist', { recursive: true });
const noMeriyah = { name: 'no-meriyah', setup(b) {
  b.onResolve({ filter: /^meriyah$/ }, () => ({ path: 'meriyah', namespace: 'stub' }));
  b.onLoad({ filter: /.*/, namespace: 'stub' }, () => ({ contents: 'export const parseScript = () => { throw new Error("no player JS"); }; export const parse = parseScript;' }));
} };
const make = async (name, entry, minify, plugins = []) => {
  const r = await build({ entryPoints: [entry], bundle: true, format: 'esm', platform: 'neutral', mainFields: ['module', 'main'], conditions: ['import', 'default'], target: 'es2023', minify, legalComments: 'inline', charset: 'utf8', write: false, metafile: true, logLevel: 'error', plugins });
  const code = r.outputFiles[0].contents;
  writeFileSync(`dist/${name}.js`, code);
  const by = {};
  for (const [f, i] of Object.entries(Object.values(r.metafile.outputs)[0].inputs)) { const p = /node_modules\/((?:@[^/]+\/)?[^/]+)/.exec(f)?.[1] ?? 'ours'; by[p] = (by[p] ?? 0) + i.bytesInOutput; }
  console.log(`${name.padEnd(28)} ${String(code.length).padStart(9)} bytes, gzip ${gzipSync(code).length}  ${JSON.stringify(by)}`);
};
await make('direct', '../direct/plugin.js', false);
await make('direct.min', '../direct/plugin.js', true);
await make('youtubejs', 'src/plugin.js', false);
await make('youtubejs.min', 'src/plugin.js', true);
await make('youtubejs-no-meriyah.min', 'src/plugin.js', true, [noMeriyah]);
