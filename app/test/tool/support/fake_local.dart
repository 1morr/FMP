import 'dart:io';

/// 假的使用者名稱。hook 與閘門執行時用 `id -un` 讀名稱，測試在 PATH 前面放假的
/// `id`（[fakeIdPath]），不碰這台電腦真的名稱。
const fakeUser = 'vin';

/// 含家目錄路徑或使用者名稱、要被擋的行。在執行時才接起來：寫成整段的話，
/// 這個檔自己就過不了掃描。
final localLines = <String, String>{
  'a macOS path': ['', 'Users', 'alice', 'code'].join('/'),
  'a macOS path at the end of a line': ['see ', 'Users', 'alice'].join('/'),
  'a file URL': ['file://', 'Users', 'alice', 'a.log'].join('/'),
  'a Linux path': ['cd ', 'home', 'bob', 'code'].join('/'),
  'a Windows path': ['C:', 'Users', 'carol', 'code'].join(r'\'),
  'an escaped Windows path': ['"D:', 'Users', 'carol', 'code"'].join(r'\\'),
  'a Windows path with slashes': ['c:', 'users', 'carol'].join('/'),
  'a Git Bash path': ['', 'c', 'Users', 'carol'].join('/'),
  'a WSL path': ['', 'mnt', 'c', 'Users', 'carol'].join('/'),
  'the user name alone': 'owner: $fakeUser',
  'the user name capitalised': '${fakeUser.toUpperCase()} said',
  'the user name between separators': 'a-$fakeUser-orca_${fakeUser}_b',
};

/// 代稱、示範寫法，和只是剛好含有那幾個字的內容。
final placeholderLines = [
  '<資料目錄>/fmp.db and <repo>/app',
  '/Users/<name>/code and /home/<name>',
  r'C:\Users\<name> and C:\Users\%USERNAME%',
  r'/Users/$USER and /home/${USER}',
  '/Users/... and /Users/…',
  ['https://example.invalid', 'home', 'feed'].join('/'),
  ['package:app', 'home', 'page.dart'].join('/'),
  ['https://example.invalid/x', 'users', '123'].join('/'),
  'vinyl, alvin, ${fakeUser}2',
];

/// 放一個假的 `id` 在新的暫存目錄，回傳把它排在最前面的 PATH。
(Directory, String) fakeIdPath(String path) {
  final bin = Directory.systemTemp.createTempSync('fmp_fake_id_');
  File('${bin.path}/id').writeAsStringSync('#!/bin/sh\necho $fakeUser\n');
  Process.runSync('chmod', ['+x', '${bin.path}/id']);
  return (bin, '${bin.path}:$path');
}
