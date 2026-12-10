;; Tests for `(schemacs external magit magit-section)' - the port of
;; Magit's `lisp/magit-section.el'. Every expectation was measured on
;; GNU Emacs 31.1 with `(require 'magit-section)' on the same fixture
;; (the harnesses are recorded in DEPARTURES.md's 2026-12-05 section);
;; the C's nil is this tree's `#f' or `()`, and markers are compared at
;; their positions, as Emacs's `%S' of a marker does not survive a
;; process boundary.
;;--------------------------------------------------------------

(import
 (scheme base)
 (only (srfi 64) test-assert test-equal test-begin test-end)
 (only (guile) caddr procedure-name)
 (only (schemacs buffer)
       get-buffer-create *current-buffer* with-current-buffer erase-buffer
       overlays-at overlay-get)
 (only (schemacs editfns)
       point point-min point-max goto-char insert buffer-string)
 (only (schemacs marker) marker-position markerp)
 (only (oop goops) slot-ref)
 (only (schemacs textprop) get-text-property)
 (only (schemacs subr) last)
 (only (schemacs faces) *window-system*)
 (only (schemacs core eieio) oref oset slot-boundp)
 (only (schemacs core syntax-macros) dolist)
 (only (schemacs simple) set-mark activate-mark)
 (schemacs external magit magit-section))

(define (text-with-newlines)
  ;; The buffer's text with newlines shown as `|', the shape the Emacs
  ;; side of every differential printed.
  (let* ((str (buffer-string)) (n (string-length str)))
    (let loop ((i 0) (acc '()))
      (if (= i n)
          (apply string-append (reverse acc))
          (let ((c (string-ref str i)))
            (loop (+ i 1)
                  (cons (if (char=? c #\newline) "|" (string c)) acc)))))))

(define (fresh-buffer name)
  (let ((b (get-buffer-create name)))
    (with-current-buffer b (erase-buffer))
    (*current-buffer* b)
    b))

(define (field section key)
  ;; A computed slot name: EIEIO's `oref` is a macro that quotes the
  ;; slot, so the runtime reader is GOOPS's `slot-ref`.
  (let ((v (slot-ref section key)))
    (if (markerp v) (marker-position v) v)))

;;----------------------------------------------------------------
;; The section tree
;;----------------------------------------------------------------

(test-begin "schemacs_editor_magit_section_tree")

(fresh-buffer "magit-section-tree")
(with-current-buffer (get-buffer-create "magit-section-tree")
  (magit-insert-section (root #f #f)
    (insert "top\n")
    (magit-insert-section (file "a" #f)
      (magit-insert-heading "File a:")
      (insert "body a\n"))
    (magit-insert-section (hunk "h" #t)
      (magit-insert-heading "Hunk h")
      (insert "hunk text\n"))
    (magit-insert-section (eof #f #f)
      (insert "end\n"))))

(with-current-buffer (get-buffer-create "magit-section-tree")
  (test-equal "the text" "top|File a:|body a|Hunk h|hunk text|end|"
              (text-with-newlines))
  (let* ((root (magit-root-section))
         (children (oref root children)))
    (test-equal "the root's type" 'root (oref root type))
    (test-equal "the root's start" 1 (field root 'start))
    (test-equal "the root's end" 41 (field root 'end))
    (test-equal "the root's children" '(file hunk eof)
                (map (lambda (c) (oref c type)) children))
    (let ((file (car children)) (hunk (cadr children)) (eof (caddr children)))
      (test-equal "file start/content/end" '(5 13 20)
                  (list (field file 'start) (field file 'content) (field file 'end)))
      (test-equal "file value" "a" (oref file value))
      (test-equal "file not hidden" #f (oref file hidden))
      (test-equal "hunk start/content/end" '(20 27 37)
                  (list (field hunk 'start) (field hunk 'content) (field hunk 'end)))
      (test-equal "hunk value" "h" (oref hunk value))
      (test-equal "hunk hidden by HIDE" #t (oref hunk hidden))
      (test-equal "eof start/content/end" '(37 #f 41)
                  (list (field eof 'start) (field eof 'content) (field eof 'end))))
    (test-equal "current section at each position"
                '(root file file file hunk hunk hunk)
                (map (lambda (pos)
                       (goto-char pos)
                       (oref (magit-current-section) type))
                     '(1 5 6 13 20 28 36)))))

(test-end "schemacs_editor_magit_section_tree")

;;----------------------------------------------------------------
;; Child counts, the lazy washer, ident, region
;;----------------------------------------------------------------

(test-begin "schemacs_editor_magit_section_child_count")
(define (child-count-items)
  (let* ((root (magit-root-section))
         (items (car (oref root children)))
         (lazy (cadr (oref root children))))
    (values root items lazy)))

(fresh-buffer "magit-section-lazy")
(with-current-buffer (get-buffer-create "magit-section-lazy")
  (magit-insert-section (root #f #f)
    (magit-insert-section (items #f #f)
      (magit-insert-heading "Items:")
      (magit-insert-section (item 1 #f)
        (magit-insert-heading "one"))
      (magit-insert-section (item 2 #f)
        (magit-insert-heading "two")))
    (magit-insert-section (lazy #f #t)
      (magit-insert-heading "Lazy:")
      (magit-insert-section-body
        (insert "lazy body\n")))))

(with-current-buffer (get-buffer-create "magit-section-lazy")
  (test-equal "the heading's child count replaces its colon"
              "Items (2)|one|two|Lazy:|"
              (text-with-newlines))
  (let-values (((root items lazy) (child-count-items)))
    (test-equal "items not hidden" #f (oref items hidden))
    (test-equal "items children" '(1 2)
                (map (lambda (c) (oref c value)) (oref items children)))
    (test-equal "lazy hidden" #t (oref lazy hidden))
    (test-equal "lazy has a washer while hidden" #t
                (slot-boundp lazy 'washer))
    (magit-section-show lazy)
    (test-equal "showing runs the washer" "Items (2)|one|two|Lazy:|lazy body|"
                (text-with-newlines))
    (test-equal "lazy now shown" #f (oref lazy hidden))
    (test-equal "the washer slot stays bound, set to nil" #t
                (slot-boundp lazy 'washer))
    (test-equal "and its value is nil" #f (oref lazy washer))
    (magit-section-hide items)
    (test-equal "hiding items" #t (oref items hidden))
    (test-equal "hiding items does not change the text"
                "Items (2)|one|two|Lazy:|lazy body|"
                (text-with-newlines))
    (test-equal "items ident" (list (cons 'items #f) (cons 'root #f))
                (magit-section-ident items))
    (test-equal "lazy ident" (list (cons 'lazy #f) (cons 'root #f))
                (magit-section-ident lazy))
    (test-equal "get-section by ident" items
                (magit-get-section (magit-section-ident items))))
  (let* ((items (car (oref (magit-root-section) children)))
         (c1 (car (oref items children)))
         (c2 (car (last (oref items children)))))
    (test-equal "in-heading at the start" #t
                (if (magit-section-position-in-heading-p items (oref items start))
                    #t #f))
    (test-equal "the content position is not in the heading" #f
                (if (magit-section-position-in-heading-p items (oref items content))
                    #t #f))
    (test-equal "section-at" '(items item #f)
                (list (oref (magit-section-at (field items 'start)) type)
                      (oref (magit-section-at (+ 2 (marker-position
                                                    (oref items content))))
                           type)
                      (magit-section-at (point-max))))
    (goto-char (oref c1 start))
    (set-mark (point))
    (goto-char (oref c2 start))
    (activate-mark)
    (test-equal "the region selects both siblings" '(1 2)
                (map (lambda (s) (oref s value))
                     (magit-region-sections)))))

(test-end "schemacs_editor_magit_section_child_count")

;;----------------------------------------------------------------
;; Text properties: the section and the heading keymap
;;----------------------------------------------------------------

(test-begin "schemacs_editor_magit_section_properties")

(fresh-buffer "magit-section-props")
(with-current-buffer (get-buffer-create "magit-section-props")
  (magit-insert-section (root #f #f)
    (insert "top\n")
    (magit-insert-section (file "a" #f)
      (magit-insert-heading "File a:")
      (insert "body a\n"))
    (magit-insert-section (hunk "h" #t)
      (magit-insert-heading "Hunk h")
      (insert "hunk text\n"))))

(with-current-buffer (get-buffer-create "magit-section-props")
  (define (prop-type pos)
    (let ((s (get-text-property pos 'magit-section)))
      (and s (oref s type))))
  (define (has-keymap pos)
    (if (get-text-property pos 'keymap) #t #f))
  (test-equal "untagged text before the first section" '(#f #f)
              (list (prop-type 1) (has-keymap 1)))
  (test-equal "the heading carries the map" '(file #t)
              (list (prop-type 5) (has-keymap 5)))
  (test-equal "so does the heading's last character" '(file #t)
              (list (prop-type 11) (has-keymap 11)))
  (test-equal "the body does not carry the map" '(file #f)
              (list (prop-type 12) (has-keymap 12)))
  (test-equal "the second heading" '(hunk #t)
              (list (prop-type 20) (has-keymap 20)))
  (test-equal "the second body" '(hunk #f)
              (list (prop-type 26) (has-keymap 26)))
  (test-equal "past the end there is no section" #f (prop-type 37)))

(test-end "schemacs_editor_magit_section_properties")

;;----------------------------------------------------------------
;; Match, case, value-if, siblings
;;----------------------------------------------------------------

(test-begin "schemacs_editor_magit_section_match")

(fresh-buffer "magit-section-match")
(with-current-buffer (get-buffer-create "magit-section-match")
  (magit-insert-section (root #f #f)
    (insert "top\n")
    (magit-insert-section (group #f #f)
      (magit-insert-heading "Group:")
      (magit-insert-section (entry 1 #f)
        (magit-insert-heading "one"))
      (magit-insert-section (entry 2 #f)
        (magit-insert-heading "two")))))

(with-current-buffer (get-buffer-create "magit-section-match")
  (define group (car (oref (magit-root-section) children)))
  (define entry1 (car (oref group children)))
  (goto-char (oref entry1 start))
  (let ((it (magit-current-section)))
    (test-equal "the position" 15 (marker-position (oref entry1 start)))
    (test-equal "the current type" 'entry (oref it type))
    (test-equal "class, list, lineage and a wrong lineage"
                '(#t #f #t #f)
                (map (lambda (cond)
                       (if (magit-section-match cond it) #t #f))
                     (list 'entry
                           '(group)
                           (vector 'entry 'group)
                           (vector 'entry 'root))))
    (test-equal "a recursive lineage and an alternative list"
                '(#t #t)
                (map (lambda (cond)
                       (if (magit-section-match cond it) #t #f))
                     (list (vector '* 'entry)
                           '(entry missing))))
    (test-equal "magit-section-case"
                (list 'e 1)
                (magit-section-case
                  (root 'r)
                  (entry (list 'e (oref it value)))
                  (t 'x)))
    (test-equal "value-if" '(1 #f)
                (list (magit-section-value-if 'entry)
                      (magit-section-value-if 'nope)))
    (test-equal "siblings" '(2)
                (map (lambda (s) (oref s value))
                     (magit-section-siblings it))))
  (goto-char 1)
  (test-equal "point 1 is the root" 'root (oref (magit-current-section) type))
  (goto-char (point-max))
  (test-equal "point-max falls back to the root" 'root
              (oref (magit-current-section) type)))

(test-end "schemacs_editor_magit_section_match")

;;----------------------------------------------------------------
;; Section hooks and cancellation
;;----------------------------------------------------------------

(define (hook-ins-a) (insert "A\n"))
(define (hook-ins-b) (insert "B\n"))
(define (hook-ins-c) (insert "C\n"))
(define test-hook (make-parameter '()))
(magit-register-section-hook! 'test-hook test-hook)

(define (hook-names)
  (map procedure-name (test-hook)))

(test-begin "schemacs_editor_magit_section_hooks")

(magit-add-section-hook test-hook hook-ins-a)
(test-equal "added at the front" '(hook-ins-a) (hook-names))
(magit-add-section-hook test-hook hook-ins-b)
(test-equal "a second one at the front" '(hook-ins-b hook-ins-a)
            (hook-names))
(magit-add-section-hook test-hook hook-ins-c hook-ins-a #t)
(test-equal "APPEND places it after AT" '(hook-ins-b hook-ins-a hook-ins-c)
            (hook-names))
(magit-add-section-hook test-hook hook-ins-b)
(test-equal "adding a member leaves it where it is"
            '(hook-ins-b hook-ins-a hook-ins-c) (hook-names))
(magit-add-section-hook test-hook hook-ins-b hook-ins-a 'replace)
(test-equal "REPLACE puts the function where AT was" '(hook-ins-b hook-ins-c)
            (hook-names))

(fresh-buffer "magit-section-hooks")
(with-current-buffer (get-buffer-create "magit-section-hooks")
  (magit-insert-section (root #f #f)
    (insert "top\n")
    (magit-run-section-hook test-hook))
  (test-equal "running the hook" "top\nB\nC\n" (buffer-string))
  (test-equal "the hook makes no sections" '()
              (oref (magit-root-section) children))
  (erase-buffer)
  (magit-insert-section (root2 #f #f)
    (insert "keep\n")
    (magit-insert-section (gone 1 #f)
      (magit-insert-heading "Gone")
      (magit-cancel-section))
    (insert "after\n"))
  (test-equal "cancelling removes the partial section" "keep\nafter\n"
              (buffer-string))
  (test-equal "and leaves no child" '()
              (oref (magit-root-section) children)))

;; `magit-insert-headers` merges the inserted headers under the first.
(define (header-a) (magit-insert-section (ha #f #f) (magit-insert-heading "HA")))
(define (header-b) (magit-insert-section (hb #f #f) (magit-insert-heading "HB")))
(define header-hook (make-parameter '()))
(magit-register-section-hook! 'header-hook header-hook)
(magit-add-section-hook header-hook header-b)
(magit-add-section-hook header-hook header-a)

(fresh-buffer "magit-section-headers")
(with-current-buffer (get-buffer-create "magit-section-headers")
  (magit-insert-section (root #f #f)
    (insert "head\n")
    (magit-insert-headers header-hook))
  (test-equal "the headers' text" "head\nHA\nHB\n\n" (buffer-string))
  (let* ((root (magit-root-section))
         (ha (car (oref root children))))
    (test-equal "the first header is the root's only child" '(ha)
                (map (lambda (c) (oref c type)) (oref root children)))
    (test-equal "and the rest are its children" '(hb)
                (map (lambda (c) (oref c type)) (oref ha children)))
    (test-equal "the root does not name itself its child" #f
                (eq? root ha))))

(test-end "schemacs_editor_magit_section_hooks")

(test-begin "schemacs_editor_magit_section_visibility")

;; On a graphical frame `magit-section-visibility-indicators` chooses the
;; fringe pair, and `magit-section-maybe-update-visibility-indicator`
;; passes the section's start *marker* to `overlays-at` (via
;; `magit--overlay-at`). Emacs coerces it (`CHECK_FIXNUM_COERCE_MARKER`,
;; `buffer.c:3925`); the tree's `overlays-at` did the `(+ pos 1)` first
;; and raised "Wrong type argument in position 1: #<marker ...>" - which
;; is exactly what a Gtk `C-x g` reported. `*window-system*` is
;; parameterized to stand in for that frame.
(fresh-buffer "magit-section-visibility")
(with-current-buffer (get-buffer-create "magit-section-visibility")
  (magit-insert-section (root #f #f)
    (insert "top\n")
    (magit-insert-section (file "a" #f)
      (magit-insert-heading "File a:")
      (insert "body a\n"))))

(with-current-buffer (get-buffer-create "magit-section-visibility")
  (let* ((root (magit-root-section))
         (section (car (oref root children))))
    (parameterize ((*window-system* 'pgtk))
      (test-assert "a graphical visibility indicator is made without error"
                   (begin
                     (magit-section-maybe-update-visibility-indicator section)
                     #t)))
    (test-equal "the fringe indicator overlay is on the section's heading"
      '(fringe)
      (map (lambda (ov) (overlay-get ov 'magit-vis-indicator))
           (filter (lambda (ov) (overlay-get ov 'magit-vis-indicator))
                   (overlays-at (marker-position (oref section start))))))))

(test-end "schemacs_editor_magit_section_visibility")
