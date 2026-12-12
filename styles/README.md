# OmniShell styles

Optional desktop styles live here, one folder per style. OmniWM bundles Default and its generic APIs; these styles are installed separately. Open **Community** from the OmniWM status menu or **Settings > Styles & Widgets**. Install a style, then choose **Use Style**.

Contributors can try a checkout style as described in [Trying a Style](../website/src/content/docs/developers/contributing.md#trying-a-style). Follow [TEMPLATE.md](TEMPLATE.md) for each style README.

```text
<name>/
├── style.luau          English metadata, plain MAJOR.MINOR.PATCH version and style API
├── README.md           Summary, previews, behaviour, controls and credits
├── previews/           Preview images or GIFs for Community, when available
├── widgets/            Luau widgets and components
├── lib/                Shared Luau modules for this style
├── themes/             Style-owned palettes
├── shaders/            Metal effects
└── fonts/              Font files and their notices
```

Every style has `style.luau` and `README.md`; the other folders are optional. Styles in this folder never carry programs: no executable files, links or `provider` declarations. The test suite, which every release runs, checks this. Keep upstream notices in the style folder and font notices beside their fonts. Write manifest, option and widget text in English. Use Luau's `string.format` to substitute values into text and `ctx.format` for values such as byte counts and local dates.

To publish a style, put this folder's contents at the root of a public GitHub repository, or put several styles under `styles/<name>/`. A root `style.luau` takes precedence over the collection. In a collection, each manifest's `name` must match its folder. List preview file names in the manifest's `previews` field and keep the pictures in `previews/`.

Users add the repository's main-page URL through **Community > Add from GitHub…**. OmniWM reads its default branch; no release or package is needed. Increase the manifest's plain `MAJOR.MINOR.PATCH` version to offer an **Update**. Changes published at the same version do not offer one.
