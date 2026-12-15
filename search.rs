// Scores normalized UTF-8 text. Lower ranks appear first.
fn rank(text: &str, query: &str) -> i32 {
    if query.is_empty() || text.starts_with(query) { return 0; }
    if text.contains(query) { return 1; }
    if query.split_whitespace().all(|word| text.contains(word)) { return 2; }
    if query.chars().count() < 3 { return -1; }
    // Limit fuzzy matching to a short, contiguous region.
    let mut remaining = text.chars().take(1024).enumerate();
    let mut gaps = 0;
    let mut last = None;
    for letter in query.chars() {
        let Some((pos,_)) = remaining.find(|(_, c)| *c == letter) else { return -1 };
        if let Some(prev) = last { gaps += pos - prev - 1; }
        if gaps > 8 { return -1; }
        last = Some(pos);
    }
    3 + gaps as i32
}

// Caller keeps both byte buffers alive for this synchronous call.
#[no_mangle]
pub unsafe extern "C" fn clip_rank(t: *const u8, n: usize, q: *const u8, m: usize) -> i32 {
    if t.is_null() || q.is_null() { return -1; }
    let string = |ptr, len| std::str::from_utf8(std::slice::from_raw_parts(ptr, len));
    match (string(t,n), string(q,m)) {
        (Ok(text),Ok(query)) => rank(text,query),
        _ => -1,
    }
}

#[test]
fn ordering() {
    assert_eq!(rank("swift code","swift"),0);
    assert_eq!(rank("swift code","code"),1);
    assert_eq!(rank("swift code","code swift"),2);
    assert!(rank("swift code","sft") > 2);
    assert_eq!(rank("swift code","rust"),-1);
    assert_eq!(rank("hello 世界","世界"),1);
}
