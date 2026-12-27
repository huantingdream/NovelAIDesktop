// Run from the project root only when updating the bundled TypeScript compiler.
// npm install --prefix build/script-compiler --ignore-scripts --no-audit --no-fund sucrase@3.35.1 esbuild@0.25.12
// node tool/build_script_compiler.cjs
const fs = require('node:fs');
const path = require('node:path');
const deps = path.resolve(__dirname, '../build/script-compiler');
const esbuild = require(path.join(deps, 'node_modules/esbuild'));
const result = esbuild.buildSync({
  stdin: {
    contents: 'import {transform} from "sucrase";globalThis.transpile=(text)=>transform(text,{transforms:["typescript"], disableESTransforms:true}).code;',
    resolveDir: deps,
  },
  bundle: true,
  minify: true,
  write: false,
  metafile: true,
  platform: 'browser',
  format: 'iife',
  target: 'es2020',
  define: {'process.env.NODE_ENV': '"production"'},
  legalComments: 'inline',
});

const packages = new Set();
for (const file of Object.keys(result.metafile.inputs)) {
  if (file.startsWith('<')) continue;
  let dir = path.dirname(path.resolve(file));
  while (!fs.existsSync(path.join(dir, 'package.json'))) {
    if (path.dirname(dir) === dir) throw Error('Unknown package for ' + file);
    dir = path.dirname(dir);
  }
  packages.add(dir);
}
const licenses = [];
for (const dir of packages) {
  const meta = JSON.parse(fs.readFileSync(path.join(dir, 'package.json'), 'utf8'));
  const file = fs.readdirSync(dir).find(f => /^license(\.md|\.txt)?$/i.test(f));
  if (!file) throw Error('Missing license in ' + dir);
  licenses.push(meta.name + ' ' + meta.version + '\n' +
    fs.readFileSync(path.join(dir, file), 'utf8').trim());
}
const assets = path.resolve(__dirname, '../assets/scripts');
fs.mkdirSync(assets, {recursive: true});
fs.writeFileSync(path.join(assets, 'LICENSES.txt'), licenses.join('\n\n') + '\n');
fs.writeFileSync(path.join(assets, 'typescript.js'), result.outputFiles[0].text);
