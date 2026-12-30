import 'dart:io';

/// 假的使用者名稱。hook 與閘門執行時用 `id -un` 讀名稱，測試在 PATH 前面放假的
/// `id`（[fakeIdPath]），不碰這台電腦真的名稱。
const fakeUser = 'vin';

final _mac = ['', 'Users', 'alice'].join('/');
final _linux = ['', 'home', 'bob'].join('/');
final _windows = ['C:', 'Users', 'carol'].join(r'\');
final _lowerDrive = ['C:', 'users', 'carol'].join('/');
final _gitBash = ['', 'c', 'users', 'carol'].join('/');

/// 終端機色碼的 ESC。
const _esc = '\x1b';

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
  // 名稱前面緊貼著寫成字面的跳脫字元或色碼（log、JSON、網址）。
  'a macOS path after a JSON newline': '{"o":"error\\n$_mac/x"}',
  'a macOS path after a JSON tab': 'a\\t$_mac',
  'a macOS path after a colour code': '$_esc[31m$_mac',
  'a macOS path after a compiler flag': '-I$_mac/include',
  'a macOS path after an underscore': '_$_mac',
  'a macOS path after a word': 'file$_mac',
  'a macOS path on the data volume': '/System/Volumes/Data$_mac',
  'a macOS path with JSON slashes': _mac.replaceAll('/', r'\/'),
  'a macOS path in a URL query': _mac.replaceAll('/', '%2F'),
  'a macOS path with unicode slashes': _mac.replaceAll('/', r'\u002F'),
  'a folder that only starts like Shared': '${_mac}Shared',
  'a Linux path after a JSON newline': 'a\\n$_linux',
  'a Linux path after a JSON return': 'a\\r$_linux',
  'a Linux path after a colour code': '$_esc[1;31m$_linux',
  'a Linux path after an escaped colour code': '\\u001b[31m$_linux',
  'a Linux path after a hex colour code': '\\x1b[0m$_linux',
  'a Linux path after an octal colour code': '\\033[0m$_linux',
  'a Linux path after a line-clear code': '$_esc[2K$_linux',
  'the user name after a cursor code': '\\x1b[1G$fakeUser',
  'a Linux path with JSON slashes': _linux.replaceAll('/', r'\/'),
  'a Linux path in a URL query': 'p=${_linux.replaceAll('/', '%2F')}',
  'a Windows path after a JSON newline': 'a\\n$_windows',
  'a Windows path after a colour code': '$_esc[31m$_windows',
  'a Windows path after a compiler flag': '-I$_windows',
  'a lowercase Windows path after a newline': 'a\\n$_lowerDrive',
  'a lowercase Windows path with JSON slashes': _lowerDrive.replaceAll(
    '/',
    r'\/',
  ),
  'a lowercase Git Bash path after a newline': 'a\\n$_gitBash',
  'a lowercase Cygwin path': '/cygdrive$_gitBash',
  'the user name after a JSON newline': 'a\\n$fakeUser',
  'the user name after a JSON tab': 'a\\t$fakeUser',
  'the user name after a unicode escape': 'a\\u000a$fakeUser',
  'the user name after a colour code': '$_esc[32m$fakeUser$_esc[0m',
  'the user name after an escaped colour code': '\\u001b[32m$fakeUser',
  'the user name after a URL escape': 'p=%2F$fakeUser',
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
  r'a\nvinyl and a\talvin',
  ['', 'Users', 'Shared', 'fmp'].join('/'),
  ['see ', 'Users', 'Shared.'].join('/'),
];

/// 放一個假的 `id` 在新的暫存目錄，回傳把它排在最前面的 PATH。
(Directory, String) fakeIdPath(String path) {
  final bin = Directory.systemTemp.createTempSync('fmp_fake_id_');
  File('${bin.path}/id').writeAsStringSync('#!/bin/sh\necho $fakeUser\n');
  Process.runSync('chmod', ['+x', '${bin.path}/id']);
  return (bin, '${bin.path}:$path');
}
