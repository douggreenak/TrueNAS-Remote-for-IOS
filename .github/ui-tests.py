"""Prints the tests of one part of the suite: ui-tests.py PART PARTS

The UI tests are read from the source, so a new one is always in some part.
The unit tests are quick and go with the first.
"""
import pathlib
import re
import sys

part, parts = int(sys.argv[1]), int(sys.argv[2])
names = []
for file in sorted(pathlib.Path("TrueNAS RemoteUITests").glob("*.swift")):
    group = None
    for line in file.read_text().splitlines():
        if found := re.search(r"class (\w+)\s*:\s*XCTestCase", line):
            group = found[1]
        elif found := re.match(r"\s*func (test\w*)\(\)", line):
            names.append(f"TrueNAS RemoteUITests/{group}/{found[1]}")
if not names:
    sys.exit("No UI tests found")
if part == 1:
    print("TrueNAS RemoteTests")
print("\n".join(names[part - 1::parts]))
