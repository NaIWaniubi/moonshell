pub(all) suberror FsError {
  NotFound
  NotDirectory
  IsDirectory
  AlreadyExists
  InvalidPath
} derive(Eq, Debug)

pub impl Show for FsError with fn output(self : FsError, logger : &Logger) -> Unit {
  match self {
    NotFound => logger.write_string("file not found")
    NotDirectory => logger.write_string("not a directory")
    IsDirectory => logger.write_string("is a directory")
    AlreadyExists => logger.write_string("already exists")
    InvalidPath => logger.write_string("invalid path")
  }
}

pub(all) struct FsChange {
  path : String
  op : String
  before : String?
  after : String?
} derive(Eq, Debug)

pub(all) struct MemoryFS {
  mut files : @hashmap.HashMap[String, Bytes]
  mut dirs : @hashmap.HashMap[String, Bool]
  mut changes : Array[FsChange]
} derive(Debug)

fn normalize(path : String) -> String raise FsError {
  if path == "" { raise FsError::InvalidPath }
  let parts = path.split("/").to_array()
  let stack : Array[String] = []
  for part in parts {
    if part == "" || part == "." { continue }
    if part == ".." {
      if stack.length() > 0 { let _ = stack.pop() } else { raise FsError::InvalidPath }
    } else {
      stack.push(part.to_owned())
    }
  }
  "/" + stack.join("/")
}

fn parent_path(path : String) -> String {
  let chars = path.to_array()
  let mut index = 0
  for i in 0..<chars.length() { if chars[i] == '/' { index = i } }
  if index > 0 { path[0:index].to_owned() } else { "/" }
}

pub fn MemoryFS::new() -> MemoryFS {
  let dirs : @hashmap.HashMap[String, Bool] = @hashmap.HashMap([])
  dirs.set("/", true)
  { files: @hashmap.HashMap([]), dirs, changes: [] }
}

pub fn MemoryFS::mkdir(self : MemoryFS, path : String) -> Unit raise FsError {
  let normalized = normalize(path)
  if self.files.contains(normalized) { raise FsError::NotDirectory }
  if self.dirs.contains(normalized) { raise FsError::AlreadyExists }
  let parent = parent_path(normalized)
  if !self.dirs.contains(parent) { raise FsError::NotFound }
  self.dirs.set(normalized, true)
  self.changes.push(FsChange::{ path: normalized, op: "mkdir", before: None, after: None })
}

pub fn MemoryFS::write(self : MemoryFS, path : String, data : Bytes, append : Bool) -> Unit raise FsError {
  let normalized = normalize(path)
  if self.dirs.contains(normalized) { raise FsError::IsDirectory }
  let parent = parent_path(normalized)
  if !self.dirs.contains(parent) { raise FsError::NotFound }
  let before = match self.files.get(normalized) { Some(data) => Some(@utf8.decode_lossy(data)); None => None }
  if append {
    let previous = match self.files.get(normalized) { Some(data) => data; None => Bytes::from_array([]) }
    let combined = previous.to_array()
    for byte in data.iter() { combined.push(byte) }
    self.files.set(normalized, Bytes::from_array(combined[:]))
  } else {
    self.files.set(normalized, data)
  }
  let after = @utf8.decode_lossy(self.files.get(normalized).unwrap_or(data))
  self.changes.push(FsChange::{ path: normalized, op: "write", before, after: Some(after) })
}

pub fn MemoryFS::read(self : MemoryFS, path : String) -> Bytes raise FsError {
  let normalized = normalize(path)
  if self.dirs.contains(normalized) { raise FsError::IsDirectory }
  match self.files.get(normalized) { Some(data) => data; None => raise FsError::NotFound }
}

pub fn MemoryFS::exists(self : MemoryFS, path : String) -> Bool {
  let normalized = normalize(path) catch { _ => return false }
  self.files.contains(normalized) || self.dirs.contains(normalized)
}

pub fn MemoryFS::is_dir(self : MemoryFS, path : String) -> Bool {
  let normalized = normalize(path) catch { _ => return false }
  self.dirs.contains(normalized)
}

pub fn MemoryFS::list(self : MemoryFS, path : String) -> Array[String] raise FsError {
  let normalized = normalize(path)
  if !self.dirs.contains(normalized) { raise FsError::NotDirectory }
  let prefix = if normalized == "/" { "/" } else { normalized + "/" }
  let names : Array[String] = []
  for file in self.files.keys() {
    if file.has_prefix(prefix) {
      let rest = file[prefix.length():].to_owned()
      if !rest.contains("/") { names.push(rest) }
    }
  }
  for dir in self.dirs.keys() {
    if dir != normalized && dir.has_prefix(prefix) {
      let rest = dir[prefix.length():].to_owned()
      if rest != "" && !rest.contains("/") { names.push(rest + "/") }
    }
  }
  names.sort()
  names
}

pub fn MemoryFS::remove(self : MemoryFS, path : String) -> Unit raise FsError {
  let normalized = normalize(path)
  let before = match self.files.get(normalized) { Some(data) => Some(@utf8.decode_lossy(data)); None => None }
  if self.dirs.contains(normalized) {
    for file in self.files.keys() { if file.has_prefix(normalized + "/") { self.files.remove(file) } }
    for dir in self.dirs.keys() { if dir.has_prefix(normalized + "/") { self.dirs.remove(dir) } }
    self.dirs.remove(normalized)
    self.changes.push(FsChange::{ path: normalized, op: "remove", before, after: None })
  } else {
    self.files.remove(normalized)
    self.changes.push(FsChange::{ path: normalized, op: "remove", before, after: None })
  }
}

pub fn MemoryFS::revision(self : MemoryFS) -> Int {
  self.changes.length()
}

pub fn MemoryFS::changes_since(self : MemoryFS, revision : Int) -> Array[FsChange] {
  let result : Array[FsChange] = []
  for i in revision..<self.changes.length() { result.push(self.changes[i]) }
  result
}

pub fn MemoryFS::from_json(json : String) -> MemoryFS raise FsError {
  let fs = MemoryFS::new()
  let parsed = @json.parse(json) catch { _ => raise FsError::InvalidPath }
  match parsed {
    Object(fields) => {
      match fields.get("dirs") {
        Some(Array(items)) => {
          let paths : Array[String] = []
          for item in items {
            match item {
              String(path) => paths.push(path)
              _ => raise FsError::InvalidPath
            }
          }
          paths.sort_by(fn(a, b) { a.length().compare(b.length()) })
          for path in paths {
            if path != "/" { fs.mkdir(path) }
          }
        }
        None => ()
        _ => raise FsError::InvalidPath
      }
      match fields.get("files") {
        Some(Object(files)) => {
          for entry in files {
            match entry.1 {
              String(text) => {
                let normalized = normalize("/" + entry.0)
                let parts = normalized.split("/").to_array()
                let mut current = ""
                for i in 1..<(parts.length() - 1) {
                  current += "/" + parts[i].to_owned()
                  if !fs.is_dir(current) { fs.mkdir(current) }
                }
                fs.write(normalized, @utf8.encode(text), false)
              }
              _ => raise FsError::InvalidPath
            }
          }
        }
        _ => raise FsError::InvalidPath
      }
    }
    _ => raise FsError::InvalidPath
  }
  fs
}

pub fn MemoryFS::to_json(self : MemoryFS) -> String {
  let files : Map[String, Json] = Map([])
  for entry in self.files { files[entry.0] = Json::string(@utf8.decode_lossy(entry.1)) }
  let dirs = self.dirs.keys().to_array()
  let fields : Map[String, Json] = Map([])
  fields["files"] = Json::object(files)
  fields["dirs"] = Json::array(dirs.map(fn(path) { Json::string(path) }))
  Json::object(fields).stringify()
}

pub extend FsChange with Eq::{equal, not_equal}
pub extend FsChange with @debug.Debug::{to_repr}
pub extend FsError with Eq::{equal, not_equal}
pub extend FsError with @debug.Debug::{to_repr}
pub extend FsError with Show::{to_string, output}
pub extend MemoryFS with @debug.Debug::{to_repr}
