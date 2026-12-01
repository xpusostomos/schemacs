;; Tests for `(schemacs tabify)': GNU Emacs's `lisp/tabify.el'.
;;
;; Every expectation below is `emacs -Q --batch' on Emacs 31.1 answering
;; the same calls. `tab-width' is the *buffer's* (Emacs's
;; `DEFVAR_PER_BUFFER'), which is the slot `current-column' and
;; `indent-to' read, so each test sets it with
;; `set!buffer-tab-width'.

(import
 (scheme base)
 (scheme char)
 (only (srfi 64) test-equal test-begin test-end)
 (only (schemacs tabify) untabify tabify)
 (only (schemacs buffer)
       *current-buffer* get-buffer-create erase-buffer with-current-buffer
       set!buffer-tab-width)
 (only (schemacs editfns)
       insert goto-char point-min point-max buffer-string))

(setvbuf (current-output-port) 'none)

(define (in-buffer text width thunk)
  ;; TEXT current in a fresh buffer whose tab-width is WIDTH, with point
  ;; at the beginning.
  ;;--------------------------------------------------------------
  (parameterize ((*current-buffer* #f))
    (let ((b (get-buffer-create "*tabify-test*")))
      (with-current-buffer b
        (erase-buffer)
        (insert text)
        (goto-char (point-min)))
      (parameterize ((*current-buffer* b))
        (set!buffer-tab-width b width)
        (thunk b)))))

(test-begin "schemacs_editor_tabify")

;; ------------------------------------------------------------------
;; `untabify' (`tabify.el:31')
;; ------------------------------------------------------------------

(test-equal "untabify expands a tab to the next stop"
  "a       b\n"
  (in-buffer "a\tb\n" 8
    (lambda (b)
      (untabify (point-min) (point-max))
      (buffer-string))))

(test-equal "untabify follows a tab-width of 4"
  "a   b\n"
  (in-buffer "a\tb\n" 4
    (lambda (b)
      (untabify (point-min) (point-max))
      (buffer-string))))

(test-equal "untabify expands a leading tab to the stop"
  "        X\n"
  (in-buffer "\tX\n" 8
    (lambda (b)
      (untabify (point-min) (point-max))
      (buffer-string))))

;; ------------------------------------------------------------------
;; `tabify' (`tabify.el:64')
;; ------------------------------------------------------------------

(test-equal "tabify replaces a run of spaces that reaches a stop"
  "a\tb\n"
  (in-buffer "a       b\n" 8
    (lambda (b)
      (tabify (point-min) (point-max))
      (buffer-string))))

(test-equal "tabify follows a tab-width of 4"
  "a\tb\n"
  (in-buffer "a   b\n" 4
    (lambda (b)
      (tabify (point-min) (point-max))
      (buffer-string))))

;; A single space does not straddle a tab stop and stays.
(test-equal "tabify leaves one space alone"
  "a b\n"
  (in-buffer "a b\n" 8
    (lambda (b)
      (tabify (point-min) (point-max))
      (buffer-string))))

(test-equal "tabify turns eight leading spaces into a tab"
  "\tx\n"
  (in-buffer "        x\n" 8
    (lambda (b)
      (tabify (point-min) (point-max))
      (buffer-string))))

;; Nine spaces become a tab and the one leftover space.
(test-equal "tabify keeps the spaces past the last stop"
  "\t x\n"
  (in-buffer "         x\n" 8
    (lambda (b)
      (tabify (point-min) (point-max))
      (buffer-string))))

;; Two spaces that do not reach a stop stay two spaces.
(test-equal "tabify leaves a short run before a stop alone"
  "a  b\n"
  (in-buffer "a  b\n" 8
    (lambda (b)
      (tabify (point-min) (point-max))
      (buffer-string))))

;; A run that already holds a tab is not rewritten - the string is
;; already as short as tabs can make it, and Emacs answers it unchanged.
(test-equal "tabify leaves an existing tab-plus-space alone"
  "a\t b\n"
  (in-buffer "a\t b\n" 8
    (lambda (b)
      (tabify (point-min) (point-max))
      (buffer-string))))

(test-end "schemacs_editor_tabify")
