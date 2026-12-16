;; Tests for `(schemacs ansi-osc)': GNU Emacs's `lisp/ansi-osc.el'.

(import (scheme base) (scheme write)
        (only (srfi 64) test-assert test-equal test-begin test-end)
        (only (schemacs buffer) allocate-buffer set-buffer current-buffer
              *current-buffer*)
        (only (schemacs editfns) insert buffer-string point point-max)
        (only (schemacs ansi-osc)
              ansi-osc-apply-on-region ansi-osc-filter-region
              ansi-osc-handlers ansi-osc-window-title
              *ansi-osc-for-compilation-buffer* ansi-osc--marker))

(test-begin "schemacs_ansi_osc")

(test-equal "default handlers provide OSC 0, 2, 7 and 8"
  '("0" "2" "7" "8")
  (map car (ansi-osc-handlers)))

(test-equal "OSC 2 sets the window title and removes the sequence"
  '("TITLE" "AB")
  (let ((b (allocate-buffer)))
    (parameterize ((*current-buffer* #f))
      (set-buffer b)
      (insert "A\x1b]2;TITLE\x07B")
      (ansi-osc-apply-on-region 1 (point-max))
      (list (ansi-osc-window-title) (buffer-string)))))

(test-equal "filter removes complete OSC sequences"
  '("AB" #f)
  (let ((b (allocate-buffer)))
    (parameterize ((*current-buffer* #f))
      (set-buffer b)
      (insert "A\x1b]2;TITLE\x07B")
      (ansi-osc-filter-region 1 (point-max))
      (list (buffer-string) (ansi-osc--marker)))))

(test-equal "an incomplete OSC sequence is remembered and later decoded"
  '("A\x1b]2;T" "TITLE")
  (let ((b (allocate-buffer)))
    (parameterize ((*current-buffer* #f))
      (set-buffer b)
      (insert "A\x1b]2;T")
      (ansi-osc-apply-on-region 1 (point-max))
      (let ((s (buffer-string)))
        (insert "ITLE\x07")
        (ansi-osc-apply-on-region 1 (point-max))
        (list s (ansi-osc-window-title))))))

(test-equal "compilation filter option default"
  'filter
  (*ansi-osc-for-compilation-buffer*))

(test-end)
