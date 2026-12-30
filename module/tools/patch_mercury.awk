# Strict POSIX awk script to shift "mean" inside Samsung mercury*.json
# Supports:
#   - Mercury v2: "intercept": { ... "mean": <val> ... }
#   - Mercury v1: leaf { "name": "Y", ..., "mean": <val>, "intercept": 0.0 }
# Usage: awk -v delta=14.0 -f patch_mercury.awk mercury_stock.json > mercury_c.json

function count_char(s, ch,    i, n, c) {
  c = 0
  n = length(s)
  for (i = 1; i <= n; i++) {
    if (substr(s, i, 1) == ch) c++
  }
  return c
}

function shift_mean_in_line(line,    pre, mid, rest, val, new_val, s_num) {
  if (!match(line, /"mean"[ \t]*:[ \t]*[-+]?[0-9]+(\.[0-9]+)?([eE][-+]?[0-9]+)?/)) {
    return line
  }
  pre = substr(line, 1, RSTART - 1)
  mid = substr(line, RSTART, RLENGTH)
  rest = substr(line, RSTART + RLENGTH)

  if (!match(mid, /[-+]?[0-9]+(\.[0-9]+)?([eE][-+]?[0-9]+)?$/)) {
    return line
  }
  val = substr(mid, RSTART, RLENGTH) + 0.0
  new_val = val - delta
  s_num = sprintf("%.4f", new_val)
  sub(/0+$/, "", s_num)
  sub(/\.$/, ".0", s_num)
  if (s_num == "-0.0") s_num = "0.0"
  mid = substr(mid, 1, RSTART - 1) s_num
  shifted++
  return pre mid rest
}

function flush_obj(    i, l) {
  for (i = 1; i <= obj_len; i++) {
    l = obj_buf[i]
    if (obj_is_y) {
      l = shift_mean_in_line(l)
    }
    if (i == 1) {
      print obj_pre l
    } else {
      print l
    }
  }
  obj_len = 0
  obj_is_y = 0
  obj_pre = ""
  in_obj = 0
}

BEGIN {
  if (delta == "") delta = 0.0
  in_intercept = 0
  ic_depth = 0
  brace_depth = 0
  in_obj = 0
  obj_len = 0
  obj_is_y = 0
  obj_pre = ""
  shifted = 0
}

{
  line = $0
  prev_depth = brace_depth
  brace_depth += count_char(line, "{") - count_char(line, "}")

  # Mercury v2: "intercept": { ... "mean": X ... }
  # Only shifts "mean" starting at "intercept" (RSTART) up to its matching closing "}"
  if (in_intercept || match(line, /"intercept"[ \t]*:[ \t]*\{/)) {
    if (in_obj) {
      obj_is_y = 0
      flush_obj()
    }
    out = ""
    rem = line
    while (length(rem) > 0) {
      if (in_intercept) {
        end_pos = 0
        n_rem = length(rem)
        for (k = 1; k <= n_rem; k++) {
          ch = substr(rem, k, 1)
          if (ch == "{") ic_depth++
          else if (ch == "}") {
            ic_depth--
            if (ic_depth == 0) {
              end_pos = k
              break
            }
          }
        }
        if (end_pos > 0) {
          seg = substr(rem, 1, end_pos)
          out = out shift_mean_in_line(seg)
          rem = substr(rem, end_pos + 1)
          in_intercept = 0
        } else {
          out = out shift_mean_in_line(rem)
          rem = ""
        }
      } else {
        if (match(rem, /"intercept"[ \t]*:[ \t]*\{/)) {
          out = out substr(rem, 1, RSTART - 1)
          ic_prefix = substr(rem, RSTART, RLENGTH)
          after = substr(rem, RSTART + RLENGTH)
          in_intercept = 1
          ic_depth = 1
          end_pos = 0
          n_aft = length(after)
          for (k = 1; k <= n_aft; k++) {
            ch = substr(after, k, 1)
            if (ch == "{") ic_depth++
            else if (ch == "}") {
              ic_depth--
              if (ic_depth == 0) {
                end_pos = k
                break
              }
            }
          }
          if (end_pos > 0) {
            seg = ic_prefix substr(after, 1, end_pos)
            out = out shift_mean_in_line(seg)
            rem = substr(after, end_pos + 1)
            in_intercept = 0
          } else {
            seg = ic_prefix after
            out = out shift_mean_in_line(seg)
            rem = ""
          }
        } else {
          out = out rem
          rem = ""
        }
      }
    }
    print out
    next
  }

  # Mercury v1: leaf depth-2 object inside model array containing "name": "Y"
  # Handles both single-line compact objects ({...} on same line) and multi-line objects
  if (!in_obj && index(line, "{") > 0) {
    d = prev_depth
    n_line = length(line)
    out = ""
    seg_start = 1
    obj_start = 0
    obj_leaf = 1
    for (k = 1; k <= n_line; k++) {
      ch = substr(line, k, 1)
      if (ch == "{") {
        d++
        if (d == 2 && obj_start == 0) {
          out = out substr(line, seg_start, k - seg_start)
          obj_start = k
          obj_leaf = 1
        } else if (d > 2 && obj_start > 0) {
          obj_leaf = 0
        }
      } else if (ch == "}") {
        d--
        if (d == 1 && obj_start > 0) {
          seg = substr(line, obj_start, k - obj_start + 1)
          if (obj_leaf && match(seg, /"name"[ \t]*:[ \t]*"Y"/)) {
            seg = shift_mean_in_line(seg)
          }
          out = out seg
          seg_start = k + 1
          obj_start = 0
          obj_leaf = 1
        }
      }
    }
    if (obj_start > 0) {
      if (obj_leaf && d == 2) {
        in_obj = 1
        obj_len = 1
        obj_pre = out
        obj_buf[1] = substr(line, obj_start)
        obj_is_y = match(obj_buf[1], /"name"[ \t]*:[ \t]*"Y"/) ? 1 : 0
        next
      } else {
        out = out substr(line, obj_start)
      }
    } else {
      out = out substr(line, seg_start)
    }
    print out
    next
  }

  if (in_obj) {
    if (brace_depth > 2) {
      # Not a leaf v1 object (e.g. v2 outer model object); flush raw and exit v1 buffering
      obj_is_y = 0
      flush_obj()
      print line
      next
    }
    obj_len++
    obj_buf[obj_len] = line
    if (match(line, /"name"[ \t]*:[ \t]*"Y"/)) {
      obj_is_y = 1
    }
    if (brace_depth <= 1) {
      flush_obj()
    }
    next
  }

  print line
}

END {
  if (in_obj) flush_obj()
  if (delta + 0.0 != 0.0 && shifted == 0) exit 2
}
