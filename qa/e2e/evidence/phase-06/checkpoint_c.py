import csv
import io

def export_tasks_csv(tasks):
    required_keys = {"id", "title", "done", "tag"}
    for i, task in enumerate(tasks):
        if not isinstance(task, dict):
            raise ValueError(f"Task at index {i} is not a dict, got {type(task).__name__}")
        missing = required_keys - task.keys()
        if missing:
            raise ValueError(f"Task at index {i} missing keys: {', '.join(sorted(missing))}")
        if not isinstance(task.get("title"), str):
            raise ValueError(f"Task at index {i} 'title' must be a string")
        if not isinstance(task.get("done"), bool):
            raise ValueError(f"Task at index {i} 'done' must be a bool")
        tag_val = task.get("tag")
        if tag_val is not None and not isinstance(tag_val, str):
            raise ValueError(f"Task at index {i} 'tag' must be str or None")
        id_val = task.get("id")
        if not isinstance(id_val, (int, str)):
            raise ValueError(f"Task at index {i} 'id' must be int or str")
    def _sanitise(value):
        s = str(value)
        if s and s[0] in ("=", "+", "-", "@", "\t", "\r"):
            return "'" + s
        return s
    output = io.StringIO()
    writer = csv.writer(output, dialect="excel")
    writer.writerow(["id", "title", "done", "tag"])
    for task in tasks:
        writer.writerow([
            task["id"],
            _sanitise(task["title"]),
            "true" if task["done"] else "false",
            _sanitise(task["tag"]) if task["tag"] is not None else "",
        ])
    return output.getvalue()
