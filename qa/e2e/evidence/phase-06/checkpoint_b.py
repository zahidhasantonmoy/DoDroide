import argparse
import sys

def parse_filter_query(raw_args):
    result: dict = {"tag": None, "status": "open", "sort": "id"}
    i = 0
    n = len(raw_args)
    while i < n:
        arg = raw_args[i]
        if arg == "--tag":
            i += 1
            if i >= n:
                raise ValueError("--tag requires a value")
            result["tag"] = raw_args[i]
            i += 1
            continue
        if arg == "--open":
            if result["status"] == "all":
                raise ValueError("--open and --all are mutually exclusive")
            result["status"] = "open"
            i += 1
            continue
        if arg == "--all":
            if result["status"] == "open":
                raise ValueError("--open and --all are mutually exclusive")
            result["status"] = "all"
            i += 1
            continue
        if arg == "--sort":
            i += 1
            if i >= n:
                raise ValueError("--sort requires a value (id or title)")
            val = raw_args[i]
            if val not in ("id", "title"):
                raise ValueError(f"--sort must be 'id' or 'title', got '{val}'")
            result["sort"] = val
            i += 1
            continue
        if arg.startswith("--"):
            raise ValueError(f"unknown flag: {arg}")
        i += 1
    return result
