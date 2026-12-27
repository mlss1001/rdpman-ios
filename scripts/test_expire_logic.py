#!/usr/bin/env python3
"""用 Python 复刻 Swift 版 ExpireDate 的日期算法并跑 NOTES.md 里的验收例子。
（只是算法口径校验；不是对 Swift 代码本身的编译/运行测试。）
"""
import datetime

def parse(s):
    s = s.strip()
    if not s:
        return None
    for a, b in (("年", "-"), ("月", "-"), ("日", ""), ("/", "-"), (".", "-")):
        s = s.replace(a, b)
    parts = s.split("-")
    try:
        if len(parts) == 1:
            if len(parts[0]) != 8:
                return None
            y, m, d = int(parts[0][:4]), int(parts[0][4:6]), int(parts[0][6:8])
        elif len(parts) >= 3:
            y, m, d = int(parts[0]), int(parts[1]), int(parts[2])
        else:
            return None
        return datetime.date(y, m, d)
    except ValueError:
        return None

def add_month(d):
    y = d.year + (d.month - 1 + 1) // 12
    m = (d.month - 1 + 1) % 12 + 1
    dim = [31, 29 if (y % 4 == 0 and y % 100 != 0) or y % 400 == 0 else 28,
           31, 30, 31, 30, 31, 31, 30, 31, 30, 31][m - 1]
    return datetime.date(y, m, min(d.day, dim))

def next_month_expire(d):
    return add_month(d) - datetime.timedelta(days=1)

def renew(base, today):
    b = parse(base)
    if b is not None and (b - today).days >= 0:
        return next_month_expire(b)
    return next_month_expire(today)

def main():
    assert parse("2026-10-23") == datetime.date(2026, 10, 23)
    assert parse("2026/10/23") == datetime.date(2026, 10, 23)
    assert parse("2026.10.23") == datetime.date(2026, 10, 23)
    assert parse("2026年10月23日") == datetime.date(2026, 10, 23)
    assert parse("20261023") == datetime.date(2026, 10, 23)
    assert parse("2026-02-30") is None
    assert parse("") is None

    assert next_month_expire(datetime.date(2026, 9, 24)) == datetime.date(2026, 10, 23)
    assert next_month_expire(datetime.date(2026, 1, 31)) == datetime.date(2026, 2, 27)
    assert next_month_expire(datetime.date(2026, 12, 31)) == datetime.date(2027, 1, 30)

    today = datetime.date(2026, 9, 24)
    assert renew("2026-09-14", today) == datetime.date(2026, 10, 23)
    assert renew("2026-09-23", today) == datetime.date(2026, 10, 23)
    assert renew("2026-09-27", today) == datetime.date(2026, 10, 26)
    assert renew("2026-10-25", today) == datetime.date(2026, 11, 24)
    print("ExpireDate algorithm checks passed")


if __name__ == "__main__":
    main()
