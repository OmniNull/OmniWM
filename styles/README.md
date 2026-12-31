# OmniShell styles

Optional desktop styles live here, one folder per style. OmniWM includes Default and its generic APIs. You can add the other styles separately. Open **Community** from the OmniWM status menu or from **Edit Bar** on the bar. Under **Styles**, click **+** to try one in a draft, then **Use It** to switch.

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

## Styles in OmniWM’s repository

The styles in this folder also have `previews/block-light.heic` and `previews/block-dark.heic`, small pictures of their real bar for Community. Redraw them after changing how a bar looks:

```sh
OMNIWM_BLOCK_PICTURES=1 swift test --filter testEveryStyleOfOursHasItsBlock
```

A new style in this folder also needs its colors in `CommunityLook.styles`. The same test checks both.

Use your GitHub login as `author` in `style.luau`. Community checks that account for a public GitHub Sponsors page. Styles credited to `OmniNull` show **Sponsor OmniWM on GitHub**.

## Styles in your own repository

To publish a style, put this folder's contents at the root of a public GitHub repository, or put several styles under `styles/<name>/`. A root `style.luau` takes precedence over the collection. In a collection, each manifest's `name` must match its folder. List preview file names in the manifest's `previews` field and keep the pictures in `previews/`.

The public catalog uses your first screenshot on the shelf unless you supply a [block picture](https://omniwm.app/omnishell/guides/publish/#your-block). Choose one still PNG, `block-small.png` (360 × 180), `block-medium.png` (760 × 180) or `block-large.png` (760 × 500). List it in `previews` alongside the screenshots. **Sponsor** appears automatically for repository owners with a public GitHub Sponsors page.

For a bar at the side, include `"vertical"` in the style’s `tags`. In **Community**, choose **… > Add from GitHub…**, paste the repository’s main URL and choose **Show Them**. Open a style’s block to add it. OmniWM reads its default branch. You can try the style without making a release. Increase the manifest's plain `MAJOR.MINOR.PATCH` version to offer an **Update**. Changes published at the same version do not offer one.
