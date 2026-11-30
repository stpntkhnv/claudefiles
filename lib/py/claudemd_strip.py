import os
import sys
import tempfile


def strip(lines, name):
    begin = f"# >>> claudefiles:{name} >>>"
    end = f"# <<< claudefiles:{name} <<<"
    out, i, changed = [], 0, False
    while i < len(lines):
        if lines[i].rstrip("\r\n") == begin:
            j = i + 1
            while j < len(lines) and lines[j].rstrip("\r\n") != end:
                j += 1
            if j < len(lines):
                if out and out[-1] in ("\n", "\r\n"):
                    out.pop()
                i = j + 1
                changed = True
                continue
        out.append(lines[i])
        i += 1
    return out, changed


def main():
    path, names = sys.argv[1], sys.argv[2:]
    if os.path.islink(path) or not os.path.isfile(path):
        return
    with open(path, newline="") as f:
        lines = f.readlines()
    changed = False
    for name in names:
        lines, c = strip(lines, name)
        changed = changed or c
    if not changed:
        return
    mode = os.stat(path).st_mode & 0o777
    fd, tmp = tempfile.mkstemp(dir=os.path.dirname(os.path.abspath(path)), prefix=".claudemd-")
    with os.fdopen(fd, "w", newline="") as f:
        f.writelines(lines)
    os.chmod(tmp, mode)
    os.replace(tmp, path)


main()
