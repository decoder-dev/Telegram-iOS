#!/usr/bin/env python3
"""Keep a Bazel disk or repository cache under a size budget.

Codemagic stores at most 3 GB of workflow cache on a personal account and
10 GB on a team account. GitHub Actions stores 10 GB per repository. An
unbounded Telegram disk cache grows past those limits, the upload is dropped,
and the next build starts cold. Deleting the oldest cache files is safe: a
missing entry is a rebuild, not a corrupt cache.
"""

import os
import sys


def cache_files(root):
    files = []
    total = 0
    for directory, _, names in os.walk(root):
        for name in names:
            path = os.path.join(directory, name)
            try:
                stat = os.stat(path)
            except OSError:
                continue
            if not os.path.isfile(path):
                continue
            files.append((stat.st_mtime, stat.st_size, path))
            total += stat.st_size
    return total, files


def prune(root, max_bytes):
    if not os.path.isdir(root) or max_bytes < 0:
        return 0, 0
    total, files = cache_files(root)
    if total <= max_bytes:
        return total, 0
    files.sort()
    removed = 0
    for _, size, path in files:
        if total <= max_bytes:
            break
        try:
            os.remove(path)
        except OSError:
            continue
        total -= size
        removed += 1
    return total, removed


def parse_limit(text):
    value = text.strip().upper()
    multipliers = {'K': 1024, 'M': 1024 ** 2, 'G': 1024 ** 3}
    if value[-1:] in multipliers:
        return int(float(value[:-1]) * multipliers[value[-1]])
    return int(value)


def main(argv):
    if len(argv) != 3:
        sys.stderr.write('usage: prune_bazel_caches.py CACHE_DIR MAX_SIZE\n')
        return 2
    root, limit = argv[1], parse_limit(argv[2])
    remaining, removed = prune(root, limit)
    print('Pruned {} cache files from {}; {} bytes remain (limit {}).'.format(
        removed, root, remaining, limit
    ))
    return 0


if __name__ == '__main__':
    sys.exit(main(sys.argv))
