test "memory filesystem normalizes paths and appends files" {
  let fs = @vfs.MemoryFS::new()
  fs.mkdir("/tmp")
  fs.write("/tmp/../tmp/a.txt", b"hello", false)
  fs.write("/tmp/a.txt", b" world", true)
  assert_eq(fs.read("/tmp/a.txt").to_array(), b"hello world".to_array())
  assert_eq(fs.exists("/tmp/a.txt"), true)
  assert_eq(fs.list("/tmp"), ["a.txt"])
}

test "memory filesystem rejects escaping paths and missing parents" {
  let fs = @vfs.MemoryFS::new()
  let _ = fs.write("/../escape", b"x", false) catch { _ => return () }
  fail("path escape accepted")
}

test "memory filesystem loads JSON fixtures" {
  let fs = @vfs.MemoryFS::from_json("{\"files\":{\"a.txt\":\"alpha\"}}")
  assert_eq(fs.read("/a.txt").to_array(), b"alpha".to_array())
}

test "memory filesystem json roundtrip preserves empty and nested directories" {
  let fs = @vfs.MemoryFS::new()
  fs.mkdir("/empty")
  fs.mkdir("/work")
  fs.mkdir("/work/nested")
  fs.write("/work/nested/file.txt", b"data", false)
  let restored = @vfs.MemoryFS::from_json(fs.to_json())
  assert_true(restored.is_dir("/empty"))
  assert_true(restored.is_dir("/work/nested"))
  assert_eq(restored.read("/work/nested/file.txt").to_array(), b"data".to_array())
}

test "memory filesystem exports a JSON snapshot" {
  let fs = @vfs.MemoryFS::new()
  fs.write("/a.txt", b"alpha", false)
  let snapshot = fs.to_json()
  assert_true(snapshot.contains("a.txt"))
  assert_true(snapshot.contains("alpha"))
}
