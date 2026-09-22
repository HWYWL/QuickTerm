fn sanitize_filename(name: &str) -> String {
    let base = name.rsplit(['/', '\\']).next().unwrap_or(name);
    let sanitized: String = base
        .chars()
        .map(|c| {
            if matches!(c, '<' | '>' | ':' | '"' | '|' | '?' | '*') || c.is_control() {
                '_'
            } else {
                c
            }
        })
        .collect();

    if sanitized.is_empty() {
        "zmodem_file".to_string()
    } else {
        sanitized
    }
}

/// Build an 8×CAN + 8×BS abort/cancel sequence per ZMODEM spec.
///
/// 规格给的**中止序列是 8 个连续 CAN**；接收端只对「连续」计数，多给几个是安全的上界。
/// 真机反馈过「`sz` 传到一半中止后对端不退」，多几个 CAN 能覆盖「远端只在写数据间隙读输入、
/// 恰好把一部分字节吞掉」的情况 —— 成本为 16 个字节。
fn cancel_sequence() -> Vec<u8> {
    let mut seq = vec![ZDLE; CANCEL_SEND_LEN];
    seq.extend([0x08; CANCEL_SEND_LEN]); // backspace to clean up display
    seq
}
