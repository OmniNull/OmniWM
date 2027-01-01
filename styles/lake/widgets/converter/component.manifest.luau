return {
    title = "Image converter",
    icon = "arrow.trianglehead.2.clockwise.rotate.90",
    views = { "compact", "peek", "expanded" },
    capabilities = {
        files = true,
        clipboard = true,
    },
    options = {
        format = {
            type = "choice",
            default = "png",
            choices = { "png", "jpeg", "tiff" },
            title = "Output format",
        },
    },
}
