const path = require('path');
// This player has a single fixed, blocking entry script. Retain its emitted
// HTML exactly without the general-purpose template/minifier/error-renderer
// dependency chain.
const playerHtml = Object.freeze({
  development: `<!DOCTYPE html>
<html>
  <head>
    <meta charset="utf-8">
    <title>Production</title>
  <meta name="viewport" content="width=device-width, initial-scale=1"></head>
  <body>
  <script src="index.bundle.js"></script></body>
</html>`,
  production: '<!doctype html><html><head><meta charset="utf-8"><title>Production</title><meta name="viewport" content="width=device-width,initial-scale=1"></head><body><script src="index.bundle.js"></script></body></html>',
});

class StaticPlayerHtmlPlugin {
  apply(compiler) {
    compiler.hooks.thisCompilation.tap('StaticPlayerHtmlPlugin', (compilation) => {
      compilation.hooks.processAssets.tap({
        name: 'StaticPlayerHtmlPlugin',
        stage: compiler.webpack.Compilation.PROCESS_ASSETS_STAGE_OPTIMIZE_INLINE,
      }, () => {
        const entry = compilation.entrypoints.get('index');
        const files = entry ? entry.getFiles() : [];
        const html = playerHtml[compiler.options.mode];
        // A changed entry graph must be reviewed rather than silently omitted.
        if (!Object.hasOwn(playerHtml, compiler.options.mode) ||
            compilation.entrypoints.size !== 1 ||
            files.length !== 1 || files[0] !== 'index.bundle.js' ||
            !compilation.getAsset('index.bundle.js') ||
            compilation.getAsset('index.html')) {
          throw new Error('Unexpected PlayerSource HTML/entry asset layout');
        }
        compilation.emitAsset('index.html', new compiler.webpack.sources.RawSource(html));
      });
    });
  }
}

module.exports = {
  entry: {
    index: './src/index.js',
  },
  plugins: [
    new StaticPlayerHtmlPlugin()
  ],
  output: {
    filename: '[name].bundle.js',
    path: path.resolve(__dirname, 'dist'),
    clean: true,
    publicPath: '',
  },
  module: {
    rules: [
      {
        test: /\.js$/,
        include: path.resolve(__dirname, 'src/index.js'),
      },
      {
        test: /\.css$/i,
        use: [
          'style-loader',
          'css-loader'
        ],
      },
    ],
  },
};
