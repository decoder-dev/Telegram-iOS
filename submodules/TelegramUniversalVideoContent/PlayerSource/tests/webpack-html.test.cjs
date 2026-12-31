const { test } = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const { createHash } = require('node:crypto');
const webpack = require('webpack');
const configurations = {
  development: require('../webpack.dev.js'),
  production: require('../webpack.prod.js'),
};

function build(config) {
  return new Promise((resolve, reject) => {
    const compiler = webpack(config);
    compiler.run((error, stats) => {
      compiler.close(closeError => {
        if (error || closeError) {
          reject(error || closeError);
        } else if (stats.hasErrors()) {
          reject(new Error(stats.toString({ all: false, errors: true })));
        } else {
          resolve();
        }
      });
    });
  });
}

const previousHtmlDigests = {
  development: 'eb598bb57f427f405c780458f049650d1062e3e43d45bc0c8072401c79c9682c',
  production: '6caa8c5455f84f950ac11a39cf4820b2c5e0caa64d2ff274eda3304ac88d07f9',
};

for (const mode of ['development', 'production']) {
  test(`fixed player HTML preserves previous ${mode} bytes and blocking entry`, async () => {
    const directory = fs.mkdtempSync(path.join(os.tmpdir(), 'player-html-'));
    try {
      const entry = path.join(directory, 'entry.js');
      fs.writeFileSync(entry, 'globalThis.playerFixture = true;\n');
      const output = path.join(directory, 'dist');
      const configuration = configurations[mode];
      await build({
        ...configuration,
        entry: { index: entry },
        output: { ...configuration.output, path: output },
      });
      assert.deepEqual(fs.readdirSync(output).sort(), ['index.bundle.js', 'index.html']);
      const html = fs.readFileSync(path.join(output, 'index.html'));
      assert.equal(createHash('sha256').update(html).digest('hex'), previousHtmlDigests[mode]);
      assert.match(html.toString(), /<body>\s*<script src="index\.bundle\.js"><\/script><\/body>/);
    } finally {
      fs.rmSync(directory, { recursive: true, force: true });
    }
  });
}

test('fixed player HTML rejects an unexpected additional entry rather than omitting it', async () => {
  const directory = fs.mkdtempSync(path.join(os.tmpdir(), 'player-html-'));
  try {
    const entry = path.join(directory, 'entry.js');
    fs.writeFileSync(entry, 'globalThis.playerFixture = true;\n');
    const configuration = configurations.development;
    await assert.rejects(build({
      ...configuration,
      entry: { index: entry, unexpected: entry },
      output: { ...configuration.output, path: path.join(directory, 'dist') },
    }), /Unexpected PlayerSource HTML\/entry asset layout/);
  } finally {
    fs.rmSync(directory, { recursive: true, force: true });
  }
});
