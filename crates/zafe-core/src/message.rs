const REPLACEMENT: char = '\u{FFFD}';

pub fn is_hidden(c: char) -> bool {
    let is_format = matches!(c,
        '\u{00AD}' | '\u{034F}' | '\u{061C}' | '\u{115F}' | '\u{1160}' | '\u{17B4}' | '\u{17B5}'
        | '\u{180B}'..='\u{180F}' | '\u{200B}'..='\u{200F}' | '\u{202A}'..='\u{202E}'
        | '\u{2060}'..='\u{206F}' | '\u{2800}' | '\u{3164}' | '\u{FE00}'..='\u{FE0F}'
        | '\u{FEFF}' | '\u{FFA0}' | '\u{FFF0}'..='\u{FFFB}' | '\u{E0000}'..='\u{E0FFF}');
    is_format || (c.is_control() && c != '\t')
}

fn joins_emoji(before: Option<char>, c: char) -> bool {
    let is_picture = |c: char| matches!(c, '\u{2190}'..='\u{2BFF}' | '\u{1F000}'..='\u{1FAFF}');
    match c {
        '\u{FE0F}' => before.is_some_and(is_picture),
        '\u{200D}' => before.is_some_and(|before| before == '\u{FE0F}' || is_picture(before)),
        _ => false,
    }
}

fn is_line_break(c: char) -> bool {
    matches!(
        c,
        '\n' | '\r' | '\u{000B}' | '\u{000C}' | '\u{0085}' | '\u{2028}' | '\u{2029}'
    )
}

pub fn visible_text(text: &str) -> String {
    let mut lines: Vec<String> = Vec::new();
    let mut last_was_blank = false;
    for line in text.replace("\r\n", "\n").split(is_line_break) {
        let is_blank = line.trim().is_empty();
        if !(is_blank && last_was_blank) {
            let mut before = None;
            let shown = line.chars().map(|c| {
                let is_shown = !is_hidden(c) || joins_emoji(before, c);
                before = Some(c);
                match is_shown {
                    true => c,
                    false => REPLACEMENT,
                }
            });
            lines.push(shown.collect());
        }
        last_was_blank = is_blank;
    }
    lines.join("\n")
}

pub fn hides_nothing(text: &str) -> bool {
    visible_text(text) == text
}

pub fn shown_message(memo: &[u8]) -> String {
    let text = String::from_utf8_lossy(memo);
    visible_text(text.trim_end_matches('\0'))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn hidden_characters_show_as_replacements() {
        assert_eq!(visible_text("pay \u{202E}01 ZEC"), "pay \u{FFFD}01 ZEC");
        assert_eq!(
            visible_text("a\u{0000}b\u{001B}[1m"),
            "a\u{FFFD}b\u{FFFD}[1m"
        );
        assert_eq!(
            visible_text("plain memo\n\tfor May"),
            "plain memo\n\tfor May"
        );
    }

    #[test]
    fn an_emoji_stays_whole() {
        let sent = "thanks \u{2764}\u{FE0F} \u{1F469}\u{200D}\u{1F4BB}";
        assert_eq!(visible_text(sent), sent);
        assert_eq!(visible_text("a\u{FE0F}b\u{200D}"), "a\u{FFFD}b\u{FFFD}");
    }

    #[test]
    fn a_name_with_an_invisible_letter_hides_something() {
        for hidden in ['\u{3164}', '\u{115F}', '\u{1160}', '\u{FFA0}', '\u{200B}'] {
            assert!(!hides_nothing(&format!("Alice{hidden}")), "{hidden:?}");
        }
        for plain in ["Alice", "José", "team \u{2764}\u{FE0F}"] {
            assert!(hides_nothing(plain), "{plain}");
        }
    }

    #[test]
    fn a_message_cant_push_the_page_down() {
        for gap in [
            "\n\n\n\n",
            "\r\n\r\n\r\n",
            "\u{2028}\u{2029}\u{0085}",
            "\n \n\u{00A0}\n\t\n",
        ] {
            let shown = visible_text(&format!("Invoice 7{gap}Checked on this phone"));
            assert_eq!(shown.lines().count(), 3, "{gap:?}: {shown:?}");
        }
    }

    #[test]
    fn bytes_that_are_no_text_are_shown_as_such() {
        assert_eq!(shown_message(&[b'a', 0xFF, b'b', 0, 0]), "a\u{FFFD}b");
    }
}
