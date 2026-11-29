//! Turns loose OCR line boxes into reading-order text. Boxes whose vertical
//! centres line up form one row; a wide gap inside a row becomes a tab, so a
//! table pastes into a spreadsheet as cells.

use serde::Serialize;

/// One recognized line, box normalized to 0..1 with a top-left origin.
#[derive(Clone, Debug, PartialEq, Serialize)]
pub struct TextBox {
    pub text: String,
    pub x: f64,
    pub y: f64,
    pub w: f64,
    pub h: f64,
}

impl TextBox {
    pub fn new(text: impl Into<String>, x: f64, y: f64, w: f64, h: f64) -> Self {
        Self { text: text.into(), x, y, w, h }
    }
    fn mid_y(&self) -> f64 { self.y + self.h / 2.0 }
}

pub fn rows(boxes: &[TextBox]) -> Vec<Vec<TextBox>> {
    let mut sorted = boxes.to_vec();
    sorted.sort_by(|a, b| a.mid_y().total_cmp(&b.mid_y()));
    let mut rows: Vec<Vec<TextBox>> = Vec::new();
    for b in sorted {
        if let Some(last) = rows.last_mut() {
            let r = &last[0];
            if (r.mid_y() - b.mid_y()).abs() < r.h.min(b.h) * 0.5 {
                last.push(b);
                continue;
            }
        }
        rows.push(vec![b]);
    }
    for r in rows.iter_mut() {
        r.sort_by(|a, b| a.x.total_cmp(&b.x));
    }
    rows
}

pub fn plain_text(boxes: &[TextBox], tabs: bool) -> String {
    rows(boxes)
        .iter()
        .map(|row| {
            let mut line = String::new();
            for (i, b) in row.iter().enumerate() {
                if i > 0 {
                    let prev = &row[i - 1];
                    let gap = b.x - (prev.x + prev.w);
                    line.push(if tabs && gap > prev.h * 1.5 { '\t' } else { ' ' });
                }
                line.push_str(&b.text);
            }
            line
        })
        .collect::<Vec<_>>()
        .join("\n")
}

/// Markdown table when every row has the same number (at least two) of cells.
pub fn markdown_table(boxes: &[TextBox]) -> Option<String> {
    let text = plain_text(boxes, true);
    let lines: Vec<Vec<&str>> = text.lines().map(|l| l.split('\t').collect()).collect();
    let cols = lines.first()?.len();
    if lines.len() < 2 || cols < 2 || lines.iter().any(|l| l.len() != cols) {
        return None;
    }
    let row = |cells: &Vec<&str>| format!("| {} |", cells.iter().map(|c| c.replace('|', "\\|")).collect::<Vec<_>>().join(" | "));
    let mut out = vec![row(&lines[0]), format!("|{}", " --- |".repeat(cols))];
    out.extend(lines.iter().skip(1).map(row));
    Some(out.join("\n"))
}

#[cfg(test)]
mod tests {
    use super::*;

    fn b(t: &str, x: f64, y: f64) -> TextBox { TextBox::new(t, x, y, 0.1, 0.04) }

    #[test]
    fn reading_order_and_tabs() {
        let boxes = [b("B2", 0.5, 0.21), b("A1", 0.1, 0.1), b("B1", 0.1, 0.2), b("A2", 0.5, 0.1)];
        assert_eq!(plain_text(&boxes, true), "A1\tA2\nB1\tB2");
        assert_eq!(plain_text(&boxes, false), "A1 A2\nB1 B2");
    }

    #[test]
    fn close_words_join_with_space() {
        assert_eq!(plain_text(&[b("Xin", 0.1, 0.1), b("chào", 0.21, 0.1)], true), "Xin chào");
    }

    #[test]
    fn markdown() {
        let boxes = [b("Ten", 0.1, 0.1), b("Gia", 0.5, 0.1), b("C9200", 0.1, 0.2), b("1|2", 0.5, 0.2)];
        assert_eq!(markdown_table(&boxes).unwrap(), "| Ten | Gia |\n| --- | --- |\n| C9200 | 1\\|2 |");
        assert!(markdown_table(&[b("one", 0.1, 0.1)]).is_none());
    }
}
