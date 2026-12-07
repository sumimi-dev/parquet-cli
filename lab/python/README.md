# The originals (Python)

These are the rigs the measurements were first done with, kept as they were —
one-off scripts, written to get a number *now*, with the libraries that were
at hand (pyarrow, the DuckDB CLI, `subprocess`).

They are the **"before"** of each experiment in the parent directory: the
header of every `.luau` file quotes the Python that did the same measurement.
They are not the lab — the lab is the `.luau` files, which assert their
results, keep the old way in their header, and need nothing installed but one
binary.

Run them with `python3`, and compare the two with
`lab/13-two-languages.luau`.
