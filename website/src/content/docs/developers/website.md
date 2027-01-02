---
title: Website Development
description: Run the website locally, edit documentation and demos, maintain credits, and understand deployment.
sidebar:
  order: 4
---

The OmniWM website: a landing page with animated feature demos and the knowledge base, built with [Astro](https://astro.build) + [Starlight](https://starlight.astro.build).

## Development

From a clone of the OmniWM repository, enter the website directory:

```sh
cd website
npm ci
npm run dev             # local dev server at localhost:4321
npm run build           # static build into dist/
npm run preview         # serve the built site
npm run reference:check # check the generated Luau API reference
npm run check           # type-check content and components
npm test                # run demo and documentation tests
```

Use Node.js 26.x as declared in `package.json`. The Website workflow pins 26.13.1.

## Adding or editing a knowledge-base page

Every docs page is a Markdown (`.md`) or MDX (`.mdx`) file under `src/content/docs/`, grouped by directory:

| Directory | Sidebar group |
|---|---|
| `guides/` | Getting Started |
| `features/` | Features |
| `omnishell/` | OmniShell (Guides, Configuration, Luau API Reference) |
| `config/` | OmniFlex |
| `reference/cli/` | CLI & IPC |
| `help/` | Help |
| `developers/` | Developers |

To add a page, drop a `.md` file into the right directory with this front matter:

```markdown
---
title: Page Title
description: One-sentence summary shown in search and link previews.
sidebar:
  order: 5
---

Content starts here — no `# H1`, Starlight renders the title.
```

Most sidebar groups are generated from directories. Use `sidebar.order` for those pages and check `astro.config.mjs` for explicitly listed entries. Use `:::note`, `:::tip`, and `:::caution` asides where helpful. Internal links are root-relative with a trailing slash (`/guides/install/`); links to repository files use absolute GitHub URLs. Every published page has an "Edit page" link that opens the file on GitHub, so small fixes can be PRed straight from the site.

### OmniShell documentation

OmniShell's overview keeps its published `/features/luau-shell/` URL and is linked explicitly from the OmniShell sidebar section. Its `sidebar.hidden` setting excludes it from Features. Focused guides, configuration pages and the Luau reference live under `src/content/docs/omnishell/`.

The API signatures and types come from `Sources/OmniWM/Resources/omniwm.d.luau`. After changing that file, run `npm run reference:generate` from `website/`, review the generated data and update the affected reference prose. `npm run reference:check` checks freshness and topic coverage without writing files; website CI runs it before the normal check and build. Generated data is checked in so deployments can build the website on its own. Defaults, capabilities, lifecycle rules and error behavior remain authored documentation verified against the implementation.

Complete tutorial packages live under `public/examples/omnishell/`. MDX guides use `ExampleFile.astro` to show those same files with download links. Edit the source packages so snippets and downloads stay in sync. For Luau changes, run `make luau-check` from the repository root and use the headless shell documentation example tests to verify package behavior in temporary directories.

The full contributor guide is published at `/developers/contributing/`, and this website-development guide at `/developers/website/`. Keep their Markdown pages in sync with the repository copies in `CONTRIBUTING.md` and `website/README.md`; adapt navigation links to stay within the website.

The documentation follows `main`, which can include features newer than the latest release. Place an **Unreleased** note beside each unreleased feature or setting, stating that it is available when building from `main`. Check the feature against the latest release tag before removing the note. Keep download links and the displayed release version tied to the published release.

### Checking hand-written references

The reference generator covers the OmniShell Luau API. Check these other pages against the repository when their behavior changes.

- **Settings** — Compare keys and types with `Sources/OmniWM/Resources/omniwm-config.d.luau`. Check defaults in `Sources/OmniWM/Core/Config/SettingsExport.swift` and its `SettingsExport+*.swift` extensions. Use the settings UI for the labels people see.
- **Keyboard shortcuts** — Start with `Sources/OmniWM/Core/Input/ActionCatalog.swift` and its `ActionCatalog+*.swift` extensions.
- **CLI** — Compare the command reference with `omniwmctl --help` from your build. For command arguments and layout compatibility, check `Tests/OmniWMHeadlessTests/Fixtures/IPCCommands/capability-command-descriptors.ndjson`.

## Landing page

`src/pages/index.astro` composes the sections in `src/components/landing/`: hero, the twelve feature sections (ordered most-important-first by the tag sequence in `index.astro`, layouts leading), CLI panel, testimonials, control-panel grid, trust, install, credits, sponsors, footer. The release version shown in the hero badge, the install section, and the JSON-LD structured data comes from the single constant in `src/data/site.ts`; the release helper updates that file together with `Info.plist` and refuses to prepare a release if they already differ. Credits wording stays honest: contributors *work at* the listed companies; the companies themselves don't endorse OmniWM. The animated feature mockups live in `src/components/demos/` — each demo is scene markup plus a cue table driven by the shared runner in `src/scripts/demo-timeline.js`, with all motion done by CSS transitions on the tokens in `src/styles/demo-tokens.css`. Demos start when scrolled into view, loop with a rest, and honor `prefers-reduced-motion` by showing a static frame.

Verify feature blurbs, demo labels and examples against the version in `src/data/site.ts`. That same version selects the release linked from the Install section.

## Data files

- `src/data/maintainers.ts`, `employers.ts`, `education.ts`, `contributors.ts` mirror the machine-generated credits block in the repository README (`<!-- contributors:start -->` … `<!-- contributors:end -->`). When crediting someone new, update both.
- `src/data/reporters.ts` lists people whose bug reports led to fixes. The README has no copy, so this is the only file to update.
- Before a release, run `make sponsors` from the repository root to download the published list and photo sheet, verify the SHA-256 digest and update both the app and the site. The landing page uses `src/data/sponsors.json` and `public/credits/sponsors.jpg` until it can load a newer matching pair from OmniWM-Community.
- Employer and education logos in `public/credits/` are self-hosted copies downloaded once from the README's logo URLs.

## Brand assets

Everything in `public/` named `favicon*`, `apple-touch-icon.png`, `safari-pinned-tab.svg`, and the files in `src/assets/brand/` are verbatim copies from `assets/brand/web/` — that directory is canonical. Never redraw, recolor, or re-space them; re-copy when the brand package updates. Use `omniwm-logo.svg` at 180 CSS px or wider and `omniwm-mark.svg` below that; on dark backgrounds the site renders the same untouched SVGs as a warm-ivory silhouette via a CSS filter (`brightness(0) invert(1) sepia(0.06) saturate(0.8)`) so the background stays transparent. The macOS status-bar PDF assets are app-only and never appear on the website.

## Deployment

The site deploys to DigitalOcean App Platform as a static site. The tracked `.do/app.yaml` selects the Node.js environment, uses `website` as the source directory and serves `dist` with `404.html` as the error document. `website/package.json` declares the Node.js version and the `npm run build` script. `www.omniwm.app` and DigitalOcean's `${STARTER_DOMAIN}` placeholder permanently redirect to `omniwm.app` while preserving paths. Bootstrap a fresh app with `doctl apps create --spec .do/app.yaml --wait`. Validate the tracked app spec before updates and sync back any deliberate control-panel changes. DigitalOcean's native GitHub integration redeploys the site after every push to `main`.
