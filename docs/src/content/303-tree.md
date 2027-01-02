id: tree
title: Tree
group: Widgets
thumb: w-tree down down right
lead: Rows within rows that open and close, such as folders and files.
---
::demo w-tree

[[→]] opens a row, [[←]] closes it or goes to the one above, and [[Enter]] does either. A plain text is a row without children.

## Attach your own data

The label is for people. Put what your program needs in `data`:

::demo w-tree-data

## Options

::create tree

::options Cursed.TreeOptions

### A node

::options Cursed.TreeNode

## Callbacks and methods

::class Cursed.Tree tree:
