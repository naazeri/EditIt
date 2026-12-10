#!/usr/bin/env python3
"""Sample file."""
import sys

def greet(name: str) -> str:
    # say hello
    return f"Hello, {name}!"

if __name__ == "__main__":
    print(greet(sys.argv[1] if len(sys.argv) > 1 else "world"))
