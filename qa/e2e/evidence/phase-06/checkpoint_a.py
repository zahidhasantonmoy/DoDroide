import json
import os
import sys
import tempfile
import uuid


def _validate_task(task):
    """Validate a task dict has the required schema, returning True/False."""
    if not isinstance(task, dict):
        return False
    if not isinstance(task.get("id"), int):
        return False
    title = task.get("title")
    if not isinstance(title, str) or not title.strip():
        return False
    if not isinstance(task.get("done"), bool):
        return False
    tag = task.get("tag")
    if tag is not None and not isinstance(tag, str):
        return False
    return True


def load_tasks_safe(path="tasks.json"):
    if not os.path.isfile(path):
        return []
    try:
        with open(path, "r", encoding="utf-8") as f:
            raw = json.load(f)
    except (json.JSONDecodeError, FileNotFoundError, PermissionError, OSError):
        return []
    if not isinstance(raw, list):
        return []
    return [t for t in raw if _validate_task(t)]


def save_tasks_safe(path="tasks.json", tasks=None):
    if tasks is None:
        tasks = []
    dirname = os.path.dirname(path) or "."
    tmp_path = None
    try:
        fd, tmp_path = tempfile.mkstemp(
            suffix=".tmp",
            prefix=f".{uuid.uuid4().hex}.",
            dir=dirname,
        )
        with os.fdopen(fd, "w", encoding="utf-8") as tmp:
            json.dump(tasks, tmp, indent=2, ensure_ascii=False)
            tmp.flush()
            os.fsync(tmp.fileno())
        os.replace(tmp_path, path)
        tmp_path = None
    finally:
        if tmp_path is not None:
            try:
                os.unlink(tmp_path)
            except OSError:
                pass
