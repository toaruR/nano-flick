// SPDX-License-Identifier: MIT
//! 文節の編集を C から使う窓口。build.sh が mitsume-ggml に加える (元の C API にはない)。

use std::ffi::{CStr, CString};
use std::ptr;

use mitsume_core::engine::Conversion;

use crate::ffi::{fill_candidate_list, MitsumeGgmlCandidateList};
use crate::GgmlRuntime;

const CANDIDATES: usize = 10;

/// 読みを変換し、`text` と同じ候補 (なければ最初の候補) を文節に分ける。失敗したら null。
#[no_mangle]
pub extern "C" fn nano_clauses_open(
    rt: *mut GgmlRuntime,
    context: *const libc::c_char,
    reading: *const libc::c_char,
    text: *const libc::c_char,
) -> *mut Conversion {
    if rt.is_null() || context.is_null() || reading.is_null() || text.is_null() {
        return ptr::null_mut();
    }
    let rt = unsafe { &mut *rt };
    let read = |p: *const libc::c_char| unsafe { CStr::from_ptr(p) }.to_str().ok();
    let (Some(context), Some(reading), Some(text)) = (read(context), read(reading), read(text)) else {
        return ptr::null_mut();
    };
    let Ok((candidates, mut conversion)) = rt.convert(context, reading, CANDIDATES) else { return ptr::null_mut() };
    let index = candidates.iter().position(|c| c.text == text && !c.path.is_empty()).unwrap_or(0);
    // 返された候補と conversion の中の候補は順番が違うことがあるので、文字で探し直す
    let wanted = candidates.get(index).map(|c| c.text.as_str()).unwrap_or(text);
    let index = conversion.candidates().iter().position(|c| c.text == wanted && !c.path.is_empty()).unwrap_or(0);
    match conversion.split(index) {
        Ok(segments) if !segments.is_empty() => Box::into_raw(Box::new(conversion)),
        _ => ptr::null_mut(),
    }
}

#[no_mangle]
pub extern "C" fn nano_clauses_free(clauses: *mut Conversion) {
    if !clauses.is_null() {
        drop(unsafe { Box::from_raw(clauses) });
    }
}

#[no_mangle]
pub extern "C" fn nano_clauses_count(clauses: *const Conversion) -> usize {
    if clauses.is_null() { 0 } else { unsafe { &*clauses }.segments().len() }
}

/// 文節の読みの長さ (文字数)。
#[no_mangle]
pub extern "C" fn nano_clauses_length(clauses: *const Conversion, index: usize) -> usize {
    if clauses.is_null() {
        return 0;
    }
    let clauses = unsafe { &*clauses };
    clauses.segments().get(index).map_or(0, |s| {
        let (start, end) = clauses.reading_span(s.start, s.end);
        end - start
    })
}

/// 文節の表記。`nano_string_free` で返す。
#[no_mangle]
pub extern "C" fn nano_clauses_text(clauses: *const Conversion, index: usize) -> *mut libc::c_char {
    if clauses.is_null() {
        return ptr::null_mut();
    }
    let clauses = unsafe { &*clauses };
    clauses.segments().get(index).map_or(ptr::null_mut(), |s| {
        CString::new(clauses.text(&s.edges)).unwrap_or_default().into_raw()
    })
}

#[no_mangle]
pub extern "C" fn nano_string_free(text: *mut libc::c_char) {
    if !text.is_null() {
        drop(unsafe { CString::from_raw(text) });
    }
}

/// 文節の候補。`mitsume_ggml_candidate_list_free` で返す。成功なら 0。
#[no_mangle]
pub extern "C" fn nano_clauses_options(
    rt: *mut GgmlRuntime,
    clauses: *mut Conversion,
    index: usize,
    limit: u32,
    out: *mut MitsumeGgmlCandidateList,
) -> i32 {
    if rt.is_null() || clauses.is_null() || out.is_null() {
        return -1;
    }
    let (rt, clauses) = unsafe { (&mut *rt, &mut *clauses) };
    match rt.engine.segment_candidates(clauses, index, limit as usize) {
        Ok(mut candidates) => {
            candidates.retain(|c| !c.partial); // 文節の途中までの候補は、区切りが変わるので出さない
            fill_candidate_list(candidates, out);
            0
        }
        Err(_) => -3,
    }
}

/// 文節の終わりを `delta` 文字動かし、後ろを変換し直す。動かせなければ false。
#[no_mangle]
pub extern "C" fn nano_clauses_resize(rt: *mut GgmlRuntime, clauses: *mut Conversion, index: usize, delta: i32) -> bool {
    if rt.is_null() || clauses.is_null() {
        return false;
    }
    let (rt, clauses) = unsafe { (&mut *rt, &mut *clauses) };
    rt.engine.resize(clauses, index, delta as isize).unwrap_or(false)
}

/// `.mdict` の辞書を加える。中身はメモリに写さず、ファイルのまま読む。
#[no_mangle]
pub extern "C" fn nano_dictionary_add(rt: *mut GgmlRuntime, path: *const libc::c_char) -> bool {
    if rt.is_null() || path.is_null() {
        return false;
    }
    let Ok(path) = unsafe { CStr::from_ptr(path) }.to_str() else { return false };
    unsafe { &mut *rt }.add_extra_dict(path, std::path::Path::new(path)).is_ok()
}

/// 読み全体を 1 つとみなした候補をすべて返す (絵文字、記号、単漢字を含む)。成功なら 0。
#[no_mangle]
pub extern "C" fn nano_clauses_all(rt: *mut GgmlRuntime, clauses: *mut Conversion, limit: u32, out: *mut MitsumeGgmlCandidateList) -> i32 {
    if rt.is_null() || clauses.is_null() || out.is_null() {
        return -1;
    }
    let (rt, clauses) = unsafe { (&mut *rt, &mut *clauses) };
    let Some(last) = clauses.segments().len().checked_sub(1) else { return -2 };
    match rt.engine.span_candidates(clauses, 0, last, limit as usize) {
        Ok(mut candidates) => {
            candidates.retain(|c| !c.partial);
            fill_candidate_list(candidates, out);
            0
        }
        Err(_) => -3,
    }
}
