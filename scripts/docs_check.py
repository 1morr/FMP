#!/usr/bin/env python3
"""檢查一個項目的規劃文件：現況、已知問題、階段、票、決定。

可以單獨帶走：只用 Python 3.9 以上的標準函式庫。把這一個檔複製進任何 repo，
接到 pre-commit 或 CI 就能用。

用法：
  python3 docs_check.py [ROOT]            檢查 ROOT 底下的文件（預設是目前的資料夾）
  python3 docs_check.py [ROOT] --strict   有 warn 也算失敗
  python3 docs_check.py [ROOT] --direct   列出主分支上沒有人交代過的 commit

檢查的輸出：一行一個問題，最後一行是總數。
  error docs/tickets/003-x.md:2: status "wip" is not one of todo, doing, review, done, dropped
  warn  docs/tickets/004-y.md: done but Evidence names no commit
  2 errors, 1 warning
有 error 時結束碼是 1（加了 --strict 時，有 warn 也是 1），否則是 0。
error 是格式讀不懂；warn 是檔案讀得懂，但資料缺了或過期了。
ROOT 裡有另一份 docs_check.py、內容和正在跑的這一份不一樣時，多印一行 warn（checker-copy）：
項目裡的那一份落後了，或被改過。
改了代碼、只有 `Evidence:` 而沒有 `Reviewed: <審過的 sha>` 或 `Reviewed: no` 的 commit 合成一行 warn（review-unsaid），
從最新的 `Reconciled:` 之後算起。

--direct 的輸出：一行一個 commit，舊的在前。
  <短 sha><TAB><日期><TAB><作者><TAB><標題>
主分支（HEAD 的 first-parent 線）上的 commit，符合下面任何一項就算交代過：
訊息裡有一行以 `Ticket:` 或 `Evidence:` 開頭（合併 commit 也看它帶進來的那幾個）；只改了 Markdown 或 docs/ 底下的檔；
或者它在最新一個 `Reconciled: <sha>` 指到的 commit 之前（含那一個）。

讀哪些固定的部分（這些檔的其餘內容都是自由的文字）：
  docs/STATUS.md               標題：## Next、## Waiting on you、## Unverified（## Try、## Paused 可有可無）；
                               ## Waiting on you 和 ## Try 的項目開頭可以放幾個編號：[029][問題 98]（英文寫 [issue 98]）
  docs/ISSUES.md、docs/ISSUES-closed.md（結案的搬到後面這個，寫法一樣）  標題：## <n>: <問題>；下面的欄位：- status:（open、fixed、closed）、- from:（you、agent）、- ticket:；
                               > 開頭的是原話。沒有這個檔是 warn
  docs/WORKFLOW.md             只看有沒有這個檔，沒有是 warn
  docs/ROADMAP.md              標題：## Phase <n>: <名稱>
  docs/tickets/NNN-slug.md     檔頭：status、phase、feature、reviewed、blocked、needs、risk、kind（只有 spike）、retro（只有 no）
                               標題：# <票名>（它下面第一段是給用戶看的說明）、## Request、## Done when、## Evidence、
                               ## Review（一輪一行；打回兩次以上又沒有回顧提到這張票時 warn retro-due）
  docs/decisions/NNNN-slug.md  檔頭：status、decided-by、ratified、ticket、feature、superseded-by
                               標題：# <決定的名稱>
"""

import os
import re
import subprocess
import sys

TICKET_STATUSES = ("todo", "doing", "review", "done", "dropped")
# A ticket without "kind" builds something the user can try; a spike only finds an answer.
TICKET_KINDS = ("spike",)
DECISION_STATUSES = ("accepted", "superseded")
DECIDED_BY = ("you", "together", "agent")
ISSUE_STATUSES = ("open", "fixed", "closed")
ISSUE_FROM = ("you", "agent")
STATUS_SECTIONS = ("Next", "Waiting on you", "Unverified")
TICKET_SECTIONS = ("Request", "Done when")
NEXT_LIMIT = 200  # characters; past this "## Next" has become a log and nobody reads it

TICKET_NAME = re.compile(r"^(\d{3})-([a-z0-9]+(?:-[a-z0-9]+)*)\.md$")
DECISION_NAME = re.compile(r"^(\d{4})-([a-z0-9]+(?:-[a-z0-9]+)*)\.md$")
PHASE_HEADING = re.compile(r"^Phase\s+(\d+)\s*[:：]\s*(.+)$")
SENT_BACK = re.compile(r"^\s*[-*]\s.*(打回|sent back|rejected)", re.I)
APPROVED = re.compile(r"核准|approved", re.I)
ISSUE_HEADING = re.compile(r"^#?(\d+)\s*[:：]\s*(.+)$")
ISSUE_FIELD = re.compile(r"^[-*]\s+(status|from|ticket)\s*[:：]\s*(.*)$")
SHA = re.compile(r"(?<![0-9a-zA-Z])[0-9a-f]{7,40}(?![0-9a-zA-Z])")
REFS = re.compile(r"^(?:\[(?:\d{3,4}|(?:問題|issue)\s*#?\d+)\]\s*)+", re.I)  # what a STATUS item is about: [029][問題 98]
ISSUE_REF = re.compile(r"\[(?:問題|issue)\s*#?(\d+)\]", re.I)
KEY = re.compile(r"^([A-Za-z][A-Za-z0-9_-]*)\s*:\s*(.*)$")
# Read anywhere in the message: git itself only sees trailers in the last paragraph, and a tool that adds its own there hides them.
TRAILER = re.compile(r"^(Ticket|Evidence|Issue|Reviewed|Reconciled):\s*(\S.*)$", re.I | re.M)
GIT_FILES = (".gitignore", ".gitattributes")  # nobody reviews these for what the product does
GIT_TIMEOUT = 20


class Finding(object):
    """One problem: level is "error" or "warn"; code is a stable short name."""

    def __init__(self, level, path, message, code, line=None):
        self.level = level
        self.path = path
        self.message = message
        self.code = code
        self.line = line

    def __str__(self):
        where = self.path if self.line is None else "%s:%d" % (self.path, self.line)
        return "%-5s %s: %s" % (self.level, where, self.message)


class Doc(object):
    """A parsed Markdown file: front matter, title and level-2 sections."""

    def __init__(self, path, text):
        self.path = path
        self.text = text
        self.meta = {}
        self.meta_lines = {}
        self.meta_errors = []
        self.has_front_matter = False
        self.title = None
        self.sections = []
        self.number = None
        self.findings = []
        self.flags = set()
        self._parse()

    def _parse(self):
        lines = self.text.splitlines()
        start = 0
        if lines and lines[0].strip() == "---":
            end = None
            for i in range(1, len(lines)):
                if lines[i].strip() == "---":
                    end = i
                    break
            if end is None:
                self.meta_errors.append((1, "front matter opened with --- but never closed"))
            else:
                self.has_front_matter = True
                for i in range(1, end):
                    raw = lines[i]
                    if not raw.strip() or raw.lstrip().startswith("#"):
                        continue
                    match = KEY.match(raw)
                    if not match:
                        self.meta_errors.append((i + 1, 'cannot read front matter line "%s"' % raw.strip()))
                        continue
                    key, value = match.group(1), _clean(match.group(2))
                    self.meta[key] = value
                    self.meta_lines[key] = i + 1
                start = end + 1
        body = lines[start:]
        self.sections = []
        current = None
        fence = None
        for raw in body:
            stripped = raw.strip()
            marker = stripped[:3]
            if marker in ("```", "~~~"):
                if fence is None:
                    fence = marker
                elif fence == marker:
                    fence = None
            if fence is None and marker not in ("```", "~~~"):
                if raw.startswith("# ") and self.title is None and current is None:
                    self.title = raw[2:].strip()
                    continue
                if raw.startswith("## "):
                    current = [raw[3:].strip(), []]
                    self.sections.append(current)
                    continue
            if current is not None:
                current[1].append(raw)
        self.sections = [(name, "\n".join(text).strip()) for name, text in self.sections]

    def section(self, name):
        for heading, text in self.sections:
            if heading == name:
                return text
        return None

    def intro(self):
        """Text between the title and the first level-2 heading."""
        lines = self.text.splitlines()
        out = []
        seen_title = False
        for raw in lines:
            if raw.startswith("## "):
                break
            if seen_title:
                out.append(raw)
            elif raw.startswith("# "):
                seen_title = True
        return "\n".join(out).strip()


def _clean(value):
    value = value.strip()
    if len(value) >= 2 and value[0] == value[-1] and value[0] in "\"'":
        return value[1:-1]
    if value.startswith("[") and value.endswith("]"):
        return [_clean(part) for part in value[1:-1].split(",") if part.strip()]
    return value


def needs_of(doc):
    """Ticket numbers a ticket's `needs:` names, zero-padded, in order."""
    value = doc.meta.get("needs")
    if value is None:
        return []
    text = ",".join(value) if isinstance(value, list) else str(value)
    out = []
    for number in re.findall(r"\d{1,4}", text):
        number = number.zfill(3)
        if number not in out:
            out.append(number)
    return out


def section_of(text, name):
    """The body of one level-2 section in a Markdown text, or None."""
    return Doc("", text).section(name)


def git_bytes(root, args, stdin=b""):
    """Run a read-only git command; returns stdout as bytes, or None when it fails.

    --no-optional-locks keeps git from refreshing the index, so reading never
    changes the state of a worktree someone is working in. A stuck git gives
    up after GIT_TIMEOUT seconds.
    """
    env = dict(os.environ)
    env["GIT_OPTIONAL_LOCKS"] = "0"
    env["LC_ALL"] = "C"
    try:
        done = subprocess.run(
            ["git", "--no-optional-locks", "-c", "core.fsmonitor=false", "-c", "core.quotepath=false", "-C", root] + list(args),
            input=stdin, stdout=subprocess.PIPE, stderr=subprocess.PIPE, env=env, check=False, timeout=GIT_TIMEOUT)
    except (OSError, subprocess.TimeoutExpired):
        return None
    return done.stdout if done.returncode == 0 else None


def git(root, *args):
    """git_bytes as text."""
    out = git_bytes(root, args)
    return None if out is None else out.decode("utf-8", "replace")


def git_objects(root, names):
    """Read many objects with one git process: {name: (full id, bytes)}, or (None, None) for one that is not there.

    A name git could not answer for is left out.
    """
    names = [name for name in names if "\n" not in name]
    out = git_bytes(root, ["cat-file", "--batch"], "".join(name + "\n" for name in names).encode("utf-8")) if names else None
    found, at = {}, 0
    for name in names if out else []:
        end = out.find(b"\n", at)
        if end < 0:
            break
        line = out[at:end]
        head = line.rsplit(b" ", 2)
        at = end + 1
        if len(head) == 3 and head[2].isdigit():  # "<id> <type> <size>", then that many bytes and a newline
            size = int(head[2])
            found[name] = (head[0].decode("ascii"), out[at:at + size])
            at += size + 1
        elif line.endswith((b" missing", b" ambiguous")):
            found[name] = (None, None)
        else:
            break
    return found


class History(object):
    """What git knows about the docs: file histories and main-line trailers."""

    def __init__(self, root):
        self.root = root
        self.ok = git(root, "rev-parse", "--verify", "-q", "HEAD") is not None
        self.shallow = (git(root, "rev-parse", "--is-shallow-repository") or "").strip() == "true"
        self._file_commits = None
        self._mainline = None
        self._blobs = {}
        self._commits = {}

    def preload(self, paths, shas):
        """Fetch in one go what checking these tickets will ask for.

        Starting git once per ticket takes many seconds in a project with
        hundreds of them. Anything not fetched here is still read on demand.
        """
        if not self.ok:
            return
        wanted = {}
        for path in paths:
            commits = self.file_commits(path)
            for sha, _stamp in commits[:2] + commits[-1:]:
                wanted["%s:%s" % (sha, path)] = (sha, path)
        commits = dict((sha + "^{commit}", sha) for sha in shas)
        for name, (full, data) in git_objects(self.root, list(wanted) + list(commits)).items():
            if name in commits:
                self._commits[commits[name]] = full
            else:
                self._blobs[wanted[name]] = None if data is None else data.decode("utf-8", "replace")

    def file_commits(self, path):
        """Main-line commits that changed path, newest first: [(sha, unix time)].

        A merge counts as one change against its first parent, so records
        edited inside the merge commit itself are seen.
        """
        if not self.ok:
            return []
        if self._file_commits is None:
            self._file_commits = {}
            out = git(self.root, "log", "--first-parent", "-m", "--format=%x1e%H %ct", "--name-only",
                      "--", "docs/tickets") or ""
            for block in out.split("\x1e"):
                rows = [row for row in block.splitlines() if row.strip()]
                if not rows:
                    continue
                sha, stamp = rows[0].split()
                for name in rows[1:]:
                    self._file_commits.setdefault(name, []).append((sha, int(stamp)))
        return self._file_commits.get(path, [])

    def blob(self, sha, path):
        key = (sha, path)
        if key not in self._blobs:
            self._blobs[key] = git(self.root, "show", "%s:%s" % (sha, path))
        return self._blobs[key]

    def section_changed_at(self, path, name, current_text):
        """Where one section last changed.

        Returns (rank, sha): rank counts commits back from the newest, so a
        smaller rank is more recent; rank -1 means the uncommitted working
        copy. (None, None) when the file has no history.
        """
        commits = self.file_commits(path)
        if not commits:
            return (None, None)
        newest = section_of(self.blob(commits[0][0], path) or "", name)
        if (current_text or "") != (newest or ""):
            return (-1, None)
        for rank, (sha, _stamp) in enumerate(commits):
            older = commits[rank + 1][0] if rank + 1 < len(commits) else None
            before = section_of(self.blob(older, path) or "", name) if older else None
            if (before or "") != (newest or ""):
                return (rank, sha)
        return (len(commits) - 1, commits[-1][0])

    def born_status(self, path):
        """The status a ticket had in the commit that first added it."""
        commits = self.file_commits(path)
        if not commits:
            return None
        first = self.blob(commits[-1][0], path)
        if first is None:
            return None
        return Doc(path, first).meta.get("status")

    def mainline(self):
        """First-parent commits of HEAD, newest first, with their trailers."""
        if self._mainline is None:
            self._mainline = []
            if self.ok:
                fmt = "%x1e%H%x1f%P%x1f%cs%x1f%an%x1f%s%x1f%B%x1f%ct%x1f"
                out = git(self.root, "log", "--first-parent", "-m", "--name-only", "--format=" + fmt) or ""
                for block in out.split("\x1e"):
                    parts = block.split("\x1f")
                    if len(parts) < 8:
                        continue
                    self._mainline.append({
                        "sha": parts[0].strip(),
                        "parents": parts[1].split(),
                        "date": parts[2],
                        "time": int(parts[6] or 0),
                        "author": parts[3],
                        "subject": parts[4],
                        "trailers": trailers_of(parts[5]),
                        "files": [row for row in parts[7].splitlines() if row.strip()],
                    })
        return self._mainline

    def brought(self, commit):
        """Trailers of every commit a merge brought in that changed code: [trailers]."""
        if len(commit["parents"]) < 2:
            return []
        out = git(self.root, "log", "--no-merges", "--name-only", "--format=%x1e%B%x1f", "%s..%s" % tuple(commit["parents"][:2])) or ""
        rows = [block.partition("\x1f") for block in out.split("\x1e") if block.strip()]
        return [trailers_of(text) for text, _, names in rows
                if not all(is_doc_path(name) for name in names.splitlines() if name.strip())]

    def ticket_merges(self):
        """Ticket number -> newest main-line commit carrying `Ticket: <n>`."""
        found = {}
        for commit in self.mainline():
            for value in commit["trailers"].get("ticket", []):
                for number in re.findall(r"\d{1,4}", value):
                    found.setdefault(number.zfill(3), commit)
        return found

    def issue_fixes(self):
        """Issue number -> newest main-line commit carrying `Issue: <n>`."""
        found = {}
        for commit in self.mainline():
            values = commit["trailers"].get("issue", [])
            if not values and "ticket" not in commit["trailers"]:
                values = [value for trailers in self.brought(commit) for value in trailers.get("issue", [])]
            for value in values:
                for number in re.findall(r"\d+", value):
                    found.setdefault(int(number), commit)
        return found

    def same_code(self, one, other):
        """Whether two commits differ in documents only: evidence and the review itself are written after the review."""
        out = git(self.root, "diff", "--no-renames", "--name-only", one, other)
        return out is not None and all(is_doc_path(name) for name in out.splitlines() if name.strip())

    def resolves(self, sha):
        return self.full(sha) is not None

    def full(self, sha):
        if sha not in self._commits:
            out = git(self.root, "rev-parse", "--verify", "-q", sha + "^{commit}")
            self._commits[sha] = out.strip() if out else None
        return self._commits[sha]


def trailers_of(message):
    found = {}
    for name, value in TRAILER.findall(message):
        found.setdefault(name.lower(), []).append(value.strip())
    return found


def is_doc_path(path):
    return path.startswith("docs/") or path.lower().endswith(".md")


def since_reconciled(root, history):
    """Main-line commits that changed code, newest first, back to the latest Reconciled: watermark or the
    commit that first added docs/STATUS.md, whichever comes first."""
    mainline = history.mainline()
    stop = None
    for commit in mainline:
        named = commit["trailers"].get("reconciled")
        if named:
            match = SHA.search(named[-1])
            stop = history.full(match.group(0)) if match else None
            if stop is None or stop not in [row["sha"] for row in mainline]:
                stop = commit["sha"]
            break
    # The commit that first added docs/STATUS.md is where tickets began; nothing at or before it could have had one.
    born = (git(root, "log", "--first-parent", "--diff-filter=A", "--format=%H", "--", "docs/STATUS.md") or "").split()
    start = born[-1] if born else None
    out = []
    for commit in mainline:
        if commit["sha"] in (stop, start):
            break
        if commit["files"] and all(is_doc_path(name) for name in commit["files"]):
            continue
        if not commit["files"] and len(commit["parents"]) < 2:
            continue
        out.append(commit)
    return out


def direct_commits(root):
    """Main-line commits nobody has accounted for, oldest first."""
    history = History(root)
    out = []
    for commit in since_reconciled(root, history):
        trailers = commit["trailers"]
        if "ticket" in trailers or "evidence" in trailers or "reconciled" in trailers:
            continue
        brought = history.brought(commit)
        if brought and all("ticket" in row or "evidence" in row for row in brought):
            continue
        out.append(commit)
    out.reverse()
    return out


def review_unsaid(root, history):
    """Main-line commits that changed code outside a ticket and do not say whether anyone else looked, newest first."""
    out = []
    for commit in since_reconciled(root, history):
        if commit["files"] and all(is_doc_path(name) or os.path.basename(name) in GIT_FILES for name in commit["files"]):
            continue
        rows = [commit["trailers"]] + history.brought(commit)
        if any("ticket" in row or "reconciled" in row for row in rows) or not any("evidence" in row for row in rows):
            continue  # a ticket says it in its own file; without evidence --direct lists it already
        said = [value for row in rows for value in row.get("reviewed", [])]
        if not any(value.lower() == "no" or (SHA.match(value) and history.resolves(SHA.match(value).group(0))) for value in said):
            out.append(commit)
    return out


class Project(object):
    """Everything the checker read under one repo root."""

    def __init__(self, root):
        self.root = os.path.abspath(root)
        self.findings = []
        self.status = None
        self.roadmap = None
        self.phases = []
        self.tickets = []
        self.issues = []
        self.decisions = []
        self.unread = []
        self.history = History(self.root)
        self._load()

    def _read(self, relative):
        try:
            with open(os.path.join(self.root, relative), "rb") as handle:
                return handle.read().decode("utf-8", "replace")
        except OSError:
            return None

    def _add(self, level, path, message, code, line=None, doc=None):
        finding = Finding(level, path, message, code, line)
        self.findings.append(finding)
        if doc is not None:
            doc.findings.append(finding)

    def _list(self, relative):
        try:
            return sorted(os.listdir(os.path.join(self.root, relative)))
        except OSError:
            return []

    def _load(self):
        self._load_status()
        self._load_roadmap()
        self._load_tickets()
        self._load_decisions()
        self._load_issues()
        self._check_refs()
        self._check_flow()

    def _check_flow(self):
        if self.status is None:
            return
        if self._read("docs/WORKFLOW.md") is None:
            self._add("warn", "docs/WORKFLOW.md", "file not found; how a ticket gets done and who checks it is written nowhere", "workflow-missing")
        unsaid = review_unsaid(self.root, self.history) if self.history.ok and not self.history.shallow else []
        if unsaid:
            self._add("warn", "git log", "%d commit%s changed code without saying whether anyone else reviewed it "
                      "(Reviewed: <sha>, or Reviewed: no): %s%s" % (
                          len(unsaid), "" if len(unsaid) == 1 else "s", " ".join(row["sha"][:7] for row in unsaid[:20]),
                          " ..." if len(unsaid) > 20 else ""), "review-unsaid")

    def _load_status(self):
        path = "docs/STATUS.md"
        text = self._read(path)
        if text is None:
            self._add("error", path, "file not found", "status-missing")
            return
        doc = Doc(path, text)
        self.status = doc
        for name in STATUS_SECTIONS:
            if doc.section(name) is None:
                self._add("error", path, 'missing heading "## %s"' % name, "status-section", doc=doc)
        nxt = doc.section("Next")
        if nxt is not None and not nxt:
            self._add("warn", path, '"## Next" is empty', "next-empty", doc=doc)
        elif nxt and say_line(nxt) is None:
            self._add("warn", path, '"## Next" has no "> ..." line to say next', "next-say", doc=doc)
        length = len("".join(row for row in (nxt or "").splitlines() if not row.strip().startswith(">")))
        if length > NEXT_LIMIT:
            self._add("warn", path, '"## Next" is %d characters; say only what comes next (%d at most)' % (length, NEXT_LIMIT),
                      "next-long", doc=doc)

    def _load_roadmap(self):
        path = "docs/ROADMAP.md"
        text = self._read(path)
        if text is None:
            return
        doc = Doc(path, text)
        self.roadmap = doc
        for heading, body in doc.sections:
            match = PHASE_HEADING.match(heading)
            if match:
                self.phases.append({"number": int(match.group(1)), "name": match.group(2).strip(), "text": body})
            elif heading.lower().startswith("phase"):
                self._add("warn", path, 'cannot read phase heading "## %s" (expected "## Phase 1: name")' % heading,
                          "phase-heading", doc=doc)

    def _load_tickets(self):
        folder = "docs/tickets"
        seen = {}
        merges = self.history.ticket_merges() if self.history.ok else {}
        docs = []
        for name in self._list(folder):
            path = folder + "/" + name
            if name.endswith(".md") and not os.path.isdir(os.path.join(self.root, path)):
                docs.append((name, path, Doc(path, self._read(path) or "")))
        finished = [doc for _name, _path, doc in docs if doc.meta.get("status") in ("review", "done")]
        self.history.preload([doc.path for doc in finished], set(sha for doc in finished for sha in SHA.findall(doc.text)))
        for name, path, doc in docs:
            match = TICKET_NAME.match(name)
            if not match:
                self._add("error", path, "file name is not NNN-short-name.md (three digits, lowercase, dashes)",
                          "ticket-name", doc=doc)
                self.unread.append(doc)
                continue
            doc.number = match.group(1)
            self.tickets.append(doc)
            if doc.number in seen:
                self._add("error", path, "ticket number %s is already used by %s" % (doc.number, seen[doc.number]),
                          "ticket-duplicate", doc=doc)
            seen.setdefault(doc.number, path)
            self._front_matter(doc)
            status = doc.meta.get("status")
            if doc.has_front_matter and status not in TICKET_STATUSES:
                self._add("error", path, 'status "%s" is not one of %s' % (status or "", ", ".join(TICKET_STATUSES)),
                          "ticket-status", doc.meta_lines.get("status"), doc=doc)
            if not doc.title:
                self._add("error", path, 'missing "# <title>" heading', "title", doc=doc)
            for section in TICKET_SECTIONS:
                if not doc.section(section):
                    self._add("error", path, 'missing or empty "## %s"' % section, "ticket-section", doc=doc)
            phase = doc.meta.get("phase")
            if phase is not None and not str(phase).isdigit():
                self._add("warn", path, 'phase "%s" is not a number' % phase, "ticket-phase",
                          doc.meta_lines.get("phase"), doc=doc)
            elif phase is not None and self.roadmap is not None and int(phase) not in [p["number"] for p in self.phases]:
                self._add("warn", path, "phase %s is not in docs/ROADMAP.md" % phase, "ticket-phase",
                          doc.meta_lines.get("phase"), doc=doc)
            elif phase is None and status in TICKET_STATUSES and status != "dropped":
                self._add("warn", path, "no phase", "ticket-phase", doc=doc)
            kind = doc.meta.get("kind")
            if kind is not None and kind not in TICKET_KINDS:
                self._add("warn", path, 'kind "%s" is not one of %s' % (kind, ", ".join(TICKET_KINDS)), "ticket-kind",
                          doc.meta_lines.get("kind"), doc=doc)
            if status in ("review", "done"):
                self._check_finished(doc, status, merges)

    def _check_finished(self, doc, status, merges):
        path = doc.path
        history = self.history
        evidence = doc.section("Evidence") or ""
        after_the_fact = history.ok and history.born_status(path) == "done"
        if after_the_fact:
            doc.flags.add("after-the-fact")
        if history.ok and evidence:
            done_rank, _ = history.section_changed_at(path, "Done when", doc.section("Done when"))
            proof_rank, _ = history.section_changed_at(path, "Evidence", evidence)
            if done_rank is not None and proof_rank is not None and done_rank < proof_rank:
                self._add("warn", path, '"## Done when" changed after "## Evidence" was last updated',
                          "evidence-stale", doc=doc)
        if status != "done":
            return
        shas = SHA.findall(evidence)
        can_resolve = history.ok and not history.shallow
        known = [sha for sha in shas if history.resolves(sha)] if can_resolve else shas
        if not after_the_fact:
            if not evidence:
                self._add("warn", path, 'done but "## Evidence" is empty', "evidence-missing", doc=doc)
            elif not known:
                self._add("warn", path, "done but Evidence names no commit", "evidence-commit", doc=doc)
        if can_resolve:
            for sha in shas:
                looks_like_sha = re.search(r"[a-f]", sha) and re.search(r"[0-9]", sha)
                if sha not in known and looks_like_sha:
                    self._add("warn", path, "Evidence names %s, which is not a commit here" % sha,
                              "evidence-commit", doc=doc)
        reviewed = doc.meta.get("reviewed")
        if after_the_fact and reviewed is None:
            return
        if reviewed is None:
            self._add("warn", path, 'done but no "reviewed:" commit', "review-missing", doc=doc)
        elif reviewed == "no":
            self._add("warn", path, "done without an independent review", "review-none",
                      doc.meta_lines.get("reviewed"), doc=doc)
        elif not isinstance(reviewed, str) or not SHA.match(reviewed) or len(reviewed) > 40:
            self._add("error", path, 'reviewed "%s" is neither a commit id nor "no"' % reviewed, "review-format",
                      doc.meta_lines.get("reviewed"), doc=doc)
        elif history.ok and not history.shallow:
            merge = merges.get(doc.number)
            full = history.full(reviewed)
            if full is None:
                self._add("warn", path, "reviewed %s is not a commit here" % reviewed, "review-stale",
                          doc.meta_lines.get("reviewed"), doc=doc)
            elif merge is not None:
                tip = merge["parents"][1] if len(merge["parents"]) > 1 else merge["sha"]
                if full != tip and not history.same_code(full, tip):
                    self._add("warn", path, "merged code (%s) is not the reviewed commit (%s)" % (tip[:7], full[:7]),
                              "review-stale", doc.meta_lines.get("reviewed"), doc=doc)
        if history.ok and not after_the_fact and doc.number not in merges:
            self._add("warn", path, 'done but no main-line commit has the trailer "Ticket: %s"' % doc.number,
                      "merge-missing", doc=doc)

    def _load_decisions(self):
        folder = "docs/decisions"
        seen = {}
        for name in self._list(folder):
            path = folder + "/" + name
            if not name.endswith(".md") or os.path.isdir(os.path.join(self.root, path)):
                continue
            doc = Doc(path, self._read(path) or "")
            match = DECISION_NAME.match(name)
            if not match:
                self._add("error", path, "file name is not NNNN-short-name.md (four digits, lowercase, dashes)",
                          "decision-name", doc=doc)
                self.unread.append(doc)
                continue
            doc.number = match.group(1)
            self.decisions.append(doc)
            if doc.number in seen:
                self._add("error", path, "decision number %s is already used by %s" % (doc.number, seen[doc.number]),
                          "decision-duplicate", doc=doc)
            seen.setdefault(doc.number, path)
            self._front_matter(doc)
            if doc.has_front_matter:
                status = doc.meta.get("status")
                if status not in DECISION_STATUSES:
                    self._add("error", path, 'status "%s" is not one of %s' % (status or "", ", ".join(DECISION_STATUSES)),
                              "decision-status", doc.meta_lines.get("status"), doc=doc)
                who = doc.meta.get("decided-by")
                if who not in DECIDED_BY:
                    self._add("error", path, 'decided-by "%s" is not one of %s' % (who or "", ", ".join(DECIDED_BY)),
                              "decision-who", doc.meta_lines.get("decided-by"), doc=doc)
                ratified = doc.meta.get("ratified")
                if ratified is not None and ratified not in ("yes", "no"):
                    self._add("error", path, 'ratified "%s" is not yes or no' % ratified, "decision-ratified",
                              doc.meta_lines.get("ratified"), doc=doc)
            if not doc.title:
                self._add("error", path, 'missing "# <title>" heading', "title", doc=doc)

    def _load_issues(self):
        """docs/ISSUES.md: self.issues is [{"number", "title", "status", "from", "ticket", "text", "fix"}].

        "fix" is the main-line commit that fixed it: the one with `Issue: <n>`, else the merge of its ticket.
        """
        seen = set()
        path = "docs/ISSUES.md"
        text = self._read(path)
        if text is None:
            if self.status is not None:
                self._add("warn", path, "file not found; known problems have no place to be listed", "issues-missing")
            return
        self._read_issues(path, text, seen)
        closed = self._read("docs/ISSUES-closed.md")  # where closed ones are moved, so the list people read stays short
        if closed is not None:
            before = len(self.issues)
            self._read_issues("docs/ISSUES-closed.md", closed, seen)
            for issue in self.issues[before:]:
                if issue["status"] in ("open", "fixed"):
                    self._add("warn", "docs/ISSUES-closed.md", "issue %d is %s: only closed ones belong in this file" % (issue["number"], issue["status"]),
                              "issue-archive")

    def _read_issues(self, path, text, seen):
        doc = Doc(path, text)
        rows, line = text.splitlines(), 0
        done = dict((t.number, t.meta.get("status") == "done") for t in self.tickets)
        fixes = self.history.issue_fixes() if self.history.ok else {}
        merges = self.history.ticket_merges() if self.history.ok else {}
        for heading, body in doc.sections:
            line = next(i + 1 for i in range(line, len(rows)) if rows[i].startswith("## ") and rows[i][3:].strip() == heading)
            match = ISSUE_HEADING.match(heading)
            if not match:
                self._add("error", path, 'cannot read issue heading "## %s" (expected "## 12: what is wrong")' % heading,
                          "issue-heading", line, doc=doc)
                continue
            fields, rest = {}, []
            for raw in body.splitlines():
                field = ISSUE_FIELD.match(raw)
                if field:
                    fields[field.group(1)] = field.group(2).strip()
                else:
                    rest.append(raw)
            number, status, who = int(match.group(1)), fields.get("status"), fields.get("from")
            ticket = (re.findall(r"\d+", fields.get("ticket") or "") or [None])[0]
            ticket = ticket.zfill(3) if ticket else None
            fix = fixes.get(number) or (merges.get(ticket) if done.get(ticket) else None)
            self.issues.append({"number": number, "title": match.group(2).strip(), "status": status, "from": who,
                                "ticket": ticket, "text": "\n".join(rest).strip(), "fix": fix})
            if number in seen:
                self._add("error", path, "issue %d is listed twice" % number, "issue-duplicate", line, doc=doc)
            seen.add(number)
            if status not in ISSUE_STATUSES:
                self._add("error", path, 'issue %d: status "%s" is not one of %s' % (number, status or "", ", ".join(ISSUE_STATUSES)),
                          "issue-status", line, doc=doc)
            if who not in ISSUE_FROM:
                self._add("error", path, 'issue %d: from "%s" is not one of %s' % (number, who or "", ", ".join(ISSUE_FROM)),
                          "issue-from", line, doc=doc)
            elif who == "you" and not any(raw.strip().startswith(">") for raw in rest):
                self._add("warn", path, "issue %d is from you but quotes nothing you said" % number, "issue-quote", line, doc=doc)
            if ticket and ticket not in done:
                self._add("warn", path, "issue %d: ticket %s does not exist" % (number, ticket), "ref", line, doc=doc)
            elif status == "open" and ticket and done[ticket]:
                self._add("warn", path, "issue %d is open but ticket %s is done" % (number, ticket), "issue-stale", line, doc=doc)
            elif status == "fixed" and self.history.ok and fix is None:
                self._add("warn", path, 'issue %d is fixed but no main-line commit has the trailer "Issue: %d"' % (number, number),
                          "issue-unproven", line, doc=doc)

    def _front_matter(self, doc):
        for line, message in doc.meta_errors:
            self._add("error", doc.path, message, "front-matter", line, doc=doc)
        if not doc.has_front_matter and not doc.meta_errors:
            self._add("error", doc.path, 'missing front matter (a "---" block at the top)', "front-matter", 1, doc=doc)

    def _check_refs(self):
        tickets = set(doc.number for doc in self.tickets)
        decisions = set(doc.number for doc in self.decisions)
        for doc in self.tickets:
            for number in needs_of(doc):
                if number == doc.number:
                    self._add("warn", doc.path, "needs names the ticket itself", "ref", doc.meta_lines.get("needs"), doc=doc)
                elif number not in tickets:
                    self._add("warn", doc.path, "needs %s, which is not a ticket" % number, "ref",
                              doc.meta_lines.get("needs"), doc=doc)
        for doc in self.decisions:
            ticket = doc.meta.get("ticket")
            if ticket is not None and str(ticket).zfill(3) not in tickets:
                self._add("warn", doc.path, "ticket %s does not exist" % ticket, "ref", doc.meta_lines.get("ticket"), doc=doc)
            if doc.meta.get("status") == "superseded":
                target = doc.meta.get("superseded-by")
                if target is None:
                    self._add("warn", doc.path, 'superseded but no "superseded-by:"', "ref", doc=doc)
                elif str(target).zfill(4) not in decisions:
                    self._add("warn", doc.path, "superseded-by %s does not exist" % target, "ref",
                              doc.meta_lines.get("superseded-by"), doc=doc)
        answered = set(str(doc.meta["ticket"]).zfill(3) for doc in self.decisions if doc.meta.get("ticket") is not None)
        for doc in self.tickets:
            if doc.meta.get("kind") == "spike" and doc.meta.get("status") == "done" and doc.number not in answered:
                self._add("warn", doc.path, 'spike is done but no decision has "ticket: %s"' % doc.number,
                          "answer-missing", doc=doc)
        looked_back = "\n".join(self._read("docs/retros/" + name) or "" for name in self._list("docs/retros") if name.endswith(".md"))
        for doc in self.tickets:
            times = sum(1 for row in (doc.section("Review") or "").splitlines() if SENT_BACK.search(row) and not APPROVED.search(row))
            if doc.meta.get("status") == "done" and times >= 2 and doc.meta.get("retro") != "no" and \
                    not re.search(r"(?<!\d)%s(?!\d)" % doc.number, looked_back):
                self._add("warn", doc.path, "sent back %d times and no retro looks at it; offer one, or write retro: no when the owner declines" % times,
                          "retro-due", doc=doc)
        if self.status is not None:
            for item in waiting_items(self.status) + waiting_items(self.status, "Try"):
                for ref in item["refs"]:
                    if ref not in tickets and ref not in decisions:
                        self._add("warn", self.status.path, "[%s] is neither a ticket nor a decision" % ref, "ref", doc=self.status)
            self._check_try()

    def _check_try(self):
        """"## Try" is the one place that says how to try things, so a fixed issue without an item there never gets closed."""
        trying = waiting_items(self.status, "Try")
        known = dict((issue["number"], issue["status"]) for issue in self.issues)
        for number in [number for item in trying for number in item["issues"]]:
            if number not in known:
                self._add("warn", self.status.path, "issue %d in ## Try does not exist" % number, "ref", doc=self.status)
            elif known[number] == "closed":
                self._add("warn", self.status.path, "issue %d is closed but still in ## Try" % number, "try-closed", doc=self.status)
        named = set(number for item in trying for number in item["issues"])
        tickets = set(ref for item in trying for ref in item["refs"])
        # 試法 inside the issue is how it was written before ## Try became the one place.
        lost = [issue["number"] for issue in self.issues if issue["status"] == "fixed" and issue["number"] not in named
                and issue["ticket"] not in tickets and not re.search(r"^試法\s*[:：]", issue["text"], re.M)]
        if lost:
            self._add("warn", "docs/ISSUES.md", "%d fixed issue%s with nothing in ## Try: %s" % (
                len(lost), "" if len(lost) == 1 else "s", " ".join(str(number) for number in lost)), "issue-untried")

    def pending_ratification(self):
        return [doc for doc in self.decisions
                if doc.meta.get("status") == "accepted" and doc.meta.get("decided-by") == "agent"
                and doc.meta.get("ratified") != "yes"]

    def errors(self):
        return [finding for finding in self.findings if finding.level == "error"]

    def warnings(self):
        return [finding for finding in self.findings if finding.level == "warn"]


def say_line(next_text):
    """The first "> ..." line under ## Next: the sentence the owner can say."""
    for raw in (next_text or "").splitlines():
        stripped = raw.strip()
        if stripped.startswith(">"):
            said = stripped.lstrip(">").strip()
            if said:
                return said
    return None


def bullet_items(text):
    """Top-level "- " bullets of a section, with continuation lines joined."""
    items = []
    for raw in (text or "").splitlines():
        if re.match(r"^[-*]\s+", raw):
            items.append(re.sub(r"^[-*]\s+", "", raw).rstrip())
        elif items and raw.strip() and raw[:1] in (" ", "\t"):
            items[-1] += "\n" + raw.strip()
    return items


def waiting_items(status_doc, section="Waiting on you"):
    """Bullets under ## Waiting on you (or another section): [{"ref", "refs", "issues", "text"}].

    "refs" are the ticket and decision numbers an item opens with, "ref" the first of them or None, "issues" the
    issue numbers: "[029][問題 98] Open it" gives "029", ["029"], [98] and "Open it".
    """
    out = []
    for item in bullet_items(status_doc.section(section)):
        match = REFS.match(item)
        head = match.group(0) if match else ""
        refs = re.findall(r"\[(\d{3,4})\]", head)
        out.append({"ref": refs[0] if refs else None, "refs": refs,
                    "issues": [int(number) for number in ISSUE_REF.findall(head)], "text": item[len(head):].strip()})
    return out


def other_copies(root):
    """Tracked copies of this script under ROOT whose bytes differ from the one running."""
    here = os.path.realpath(__file__)
    try:
        with open(here, "rb") as handle:
            mine = handle.read()
    except OSError:
        return []
    listed = git(root, "ls-files", "--", "docs_check.py", "*/docs_check.py")
    if listed is None:  # no git here, or git cannot run: look where a copy usually sits
        listed = "\n".join(name for name in ("docs_check.py", "scripts/docs_check.py", "tools/docs_check.py", "bin/docs_check.py")
                           if os.path.isfile(os.path.join(root, name)))
    found = []
    for relative in listed.splitlines():
        path = os.path.join(root, relative)
        if os.path.realpath(path) == here:
            continue
        try:
            with open(path, "rb") as handle:
                if handle.read() != mine:
                    found.append(relative)
        except OSError:
            pass
    return found


def main(argv):
    args = [arg for arg in argv if not arg.startswith("--")]
    flags = set(arg for arg in argv if arg.startswith("--"))
    unknown = flags - set(["--strict", "--direct", "--help"])
    if "--help" in flags or unknown or len(args) > 1:
        sys.stdout.write(__doc__)
        return 2 if unknown or len(args) > 1 else 0
    root = args[0] if args else "."
    if "--direct" in flags:
        for commit in direct_commits(root):
            sys.stdout.write("%s\t%s\t%s\t%s\n" % (commit["sha"][:7], commit["date"], commit["author"], commit["subject"]))
        return 0
    project = Project(root)
    for finding in project.findings:
        sys.stdout.write(str(finding) + "\n")
    copies = other_copies(root)
    for relative in copies:
        sys.stdout.write(str(Finding("warn", relative, "not the same as the checker that is running (%s); "
                                     "replace it with that one" % os.path.realpath(__file__), "checker-copy")) + "\n")
    errors, warnings = len(project.errors()), len(project.warnings()) + len(copies)
    sys.stdout.write("%d error%s, %d warning%s\n" % (errors, "" if errors == 1 else "s", warnings, "" if warnings == 1 else "s"))
    if errors or (warnings and "--strict" in flags):
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
