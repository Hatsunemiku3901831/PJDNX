from pjdios.common import require


def content(mod, ctx):
    if ctx["phase"] != "allocate":
        return
    pending, previous = ctx["pending"], ctx["previous"]
    occupied, art_space = ctx["occupied"], ctx["art_space"]
    reserved = ctx["feature"]["reservedSlots"]
    occupied.update(reserved)
    prior = {row["id"]: row["slot"] for row in previous}
    capacity = min(art_space, len(set(range(1, 1000)) - occupied))
    require(len(pending) <= capacity, f"本批有 {len(pending)} 首，仅余 {capacity} 个可分配的位置，已停止整批导入")
    slots = {}
    for pid in sorted(pending.keys() & prior.keys()):
        n = prior[pid]
        if n in reserved:
            print(f"{pid} 的旧编号 PV{n} 被原版过滤，将重新分配编号，保留成绩身份。")
            continue
        require(type(n) is int and 1 <= n <= 999 and n not in occupied, f"已分配的 PV 号冲突：{pid} → {n}")
        slots[pid] = n
        occupied.add(n)
    # Prefer appending after the parent PV DB. Fall back to free high slots.
    available = iter(n for n in [*range(983, 1000), *range(982, 0, -1)] if n not in occupied)
    for pid in sorted(pending.keys() - slots.keys()):
        slots[pid] = next(available, None)
        require(slots[pid] is not None, f"没有可用的 JP 曲号分配给 {pid}")
    rows = [dict(id=pid, original=pending[pid][1].pv, source=pending[pid][0], slot=slot)
            for pid, slot in sorted(slots.items(), key=lambda item: item[1])]
    ctx.update(rows=rows, capacity=capacity)
