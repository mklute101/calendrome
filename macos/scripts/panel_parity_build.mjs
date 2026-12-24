// Bundles panel_parity.tsx with the repo's esbuild. BudgetView.tsx and
// InsightsView.tsx keep their row components private; a load plugin
// appends an export line to the bundled copy so the recorder can render
// them. Nothing under src/ is written.
//
// usage: node panel_parity_build.mjs <entry.tsx> <outfile.cjs>

import { createRequire } from 'node:module';
import { readFile } from 'node:fs/promises';
import { basename } from 'node:path';

const [entry, outfile] = process.argv.slice(2);
const esbuild = createRequire(entry)('esbuild');

const EXPOSE = {
  'BudgetView.tsx': ['EnvelopeRowView'],
  'InsightsView.tsx': ['WeekTiles', 'ProjectRow', 'GoalRow', 'HabitRow', 'TrendCard', 'TotalsTable', 'LookaheadPanel'],
};

await esbuild.build({
  entryPoints: [entry],
  bundle: true,
  platform: 'node',
  format: 'cjs',
  jsx: 'automatic',
  outfile,
  logLevel: 'warning',
  loader: { '.css': 'empty' },
  plugins: [
    {
      name: 'expose-private-components',
      setup(build) {
        build.onLoad({ filter: /components\/(BudgetView|InsightsView)\.tsx$/ }, async (args) => {
          const source = await readFile(args.path, 'utf8');
          return { contents: `${source}\nexport { ${EXPOSE[basename(args.path)].join(', ')} };\n`, loader: 'tsx' };
        });
      },
    },
  ],
});
