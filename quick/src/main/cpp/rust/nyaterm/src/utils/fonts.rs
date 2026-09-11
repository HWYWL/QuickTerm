//! Font-family helpers (font-kit-free variant).
//!
//! NyaTerm's original used `font-kit` to detect monospace system fonts. On
//! HarmonyOS system-font enumeration is handled by ArkTS, so this module keeps
//! only the pure constants and the default/legacy normalization logic.

pub const DEFAULT_TERMINAL_FONT_FAMILY: &str = "\"JetBrainsMono Nerd Font Mono\", \"JetBrains Mono\", \"Cascadia Mono\", \"SF Mono\", Menlo, Monaco, Consolas, \"Liberation Mono\", monospace";
const LEGACY_DEFAULT_TERMINAL_FONT_FAMILY: &str = "\"JetBrains Mono\", \"Cascadia Mono\", \"SF Mono\", Menlo, Monaco, Consolas, \"Liberation Mono\", monospace";

#[cfg(target_os = "macos")]
pub const DEFAULT_UI_FONT_FAMILY: &str = "system-ui, -apple-system, BlinkMacSystemFont, \"PingFang SC\", \"Helvetica Neue\", Arial, sans-serif";

#[cfg(target_os = "windows")]
pub const DEFAULT_UI_FONT_FAMILY: &str =
    "system-ui, \"Segoe UI\", \"Microsoft YaHei\", \"Noto Sans SC\", Arial, sans-serif";

#[cfg(not(any(target_os = "macos", target_os = "windows")))]
pub const DEFAULT_UI_FONT_FAMILY: &str =
    "system-ui, \"Noto Sans SC\", \"Noto Sans CJK SC\", \"Helvetica Neue\", Arial, sans-serif";

/// Normalizes the configured terminal font family. Default and legacy-default
/// stacks are canonicalized to `DEFAULT_TERMINAL_FONT_FAMILY`; anything else is
/// returned unchanged (system-font detection is delegated to ArkTS).
pub fn normalize_terminal_font_family(font_family: &str) -> String {
    if is_default_terminal_font_family(font_family) || is_legacy_default_terminal_font_family(font_family)
    {
        return DEFAULT_TERMINAL_FONT_FAMILY.to_string();
    }

    font_family.to_string()
}

fn is_default_terminal_font_family(font_family: &str) -> bool {
    font_family
        .trim()
        .eq_ignore_ascii_case(DEFAULT_TERMINAL_FONT_FAMILY)
}

fn is_legacy_default_terminal_font_family(font_family: &str) -> bool {
    font_family
        .trim()
        .eq_ignore_ascii_case(LEGACY_DEFAULT_TERMINAL_FONT_FAMILY)
}

#[cfg(test)]
mod tests {
    use super::{DEFAULT_TERMINAL_FONT_FAMILY, normalize_terminal_font_family};

    #[test]
    fn normalizes_legacy_default_to_nerd_font_default() {
        assert_eq!(
            normalize_terminal_font_family(
                "\"JetBrains Mono\", \"Cascadia Mono\", \"SF Mono\", Menlo, Monaco, Consolas, \"Liberation Mono\", monospace"
            ),
            DEFAULT_TERMINAL_FONT_FAMILY
        );
    }

    #[test]
    fn keeps_current_default_terminal_font_stack() {
        assert_eq!(
            normalize_terminal_font_family(DEFAULT_TERMINAL_FONT_FAMILY),
            DEFAULT_TERMINAL_FONT_FAMILY
        );
    }

    #[test]
    fn keeps_custom_jetbrains_mono_stack() {
        assert_eq!(
            normalize_terminal_font_family("\"JetBrains Mono\", monospace"),
            "\"JetBrains Mono\", monospace"
        );
    }
}
