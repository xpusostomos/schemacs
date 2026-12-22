;; Tests for `(schemacs progmodes hideshow)' - GNU Emacs's hideshow.el.
;; Every expectation below was measured on Emacs 31.1 first (`emacs -Q
;; --batch' on the same fixture and commands); the overlay ranges, kinds
;; and display strings are Emacs's own answers.

(import
  (scheme base)
  (scheme char)
  (only (srfi 64) test-equal test-assert test-begin test-end)
  (only (oop goops) make)
  (prefix (only (schemacs test-display) <test-display>) stub:)
  (only (schemacs dispnew) current-display)
  (only (schemacs frame) *current-frame* *default-frame-alist* new-frame
        selected-window set-window-buffer!)
  (only (schemacs buffer) *current-buffer* allocate-buffer
        with-current-buffer current-buffer get-buffer-create
        set-buffer-local-value! buffer-local-value
        overlays-in overlay-get overlay-start overlay-end
        make-overlay delete-overlay overlayp buffer-left-margin-width)
  (only (schemacs editfns) insert goto-char point point-min point-max
        buffer-string char-after)
  (only (schemacs textprop) get-text-property get-char-property invisible-p)
  (only (schemacs search) search-forward)
  (only (schemacs cmds) beginning-of-line)
  (only (schemacs progmodes elisp-mode) emacs-lisp-mode)
  (only (schemacs progmodes cc-mode) c-mode)
  (only (schemacs subr) with-temp-buffer add-hook remove-hook)
  (only (schemacs simple) next-line line-move-1)
  (only (schemacs fns) line-number-at-pos)
  (only (schemacs progmodes hideshow)
        hs-minor-mode hs-minor-mode-variable hs-minor-mode-hook
        hs-indentation-mode hs-indentation-mode-variable
        hs-hide-block hs-show-block hs-hide-all hs-show-all
        hs-hide-level hs-toggle-hiding hs-toggle-all hs-cycle
        hs-hide-initial-comment-block hs-hide-block-at-point
        hs-block-positions hs-inside-comment-predicate
        hs-inside-comment-p hs-already-hidden-p hs-overlay-at
        hs-get-near-block hs-get-first-block-on-line hs-hideable-block-p
        hs-hideable-region-p hs--filter-function hs-discard-overlays
        hs--get-ellipsis hs-isearch-show hs-isearch-show-temporary
        hs-grok-mode-type hs-block-start-regexp hs-block-end-regexp
        hs-c-start-regexp hs-block-start-mdata-select
        hs-forward-sexp-function hs-adjust-block-beginning-function
        hs-looking-at-block-start-predicate hs-find-block-beginning-function
        hs-find-next-block-function hs-inside-comment-predicate
        hs-special-modes-alist
        hs-headline hs-treesit-things
        hs-hide-comment-region hs-hide-level-recursive
        hs--toggle-all-state hs-indentation--store-vars
        *hs-hide-comments-when-hiding-all* *hs-isearch-open*
        *hs-show-indicators* *hs-indicator-type* hs-indicator-type
        set!hs-indicator-type *hs-indicator-maximum-buffer-size*
        *hs-allow-nesting* *hs-set-up-overlay* *hs-cycle-filter*
        *hs-display-lines-hidden* *hs-hide-block-behavior*
        *hs-indentation-respect-end-block* hs-indentation-respect-end-block
        set!hs-indentation-respect-end-block
        hs-hide-hook hs-show-hook)
  (only (schemacs disp-table) make-display-table display-table-slot
        set-display-table-slot make-glyph-code glyph-char glyph-face))

(define fixture
  ";; top comment\n;; second line\n(defun foo (a)\n  (let ((x 1))\n    (if x\n        (progn\n          (message \"a\")\n          (message \"b\"))\n      x)))\n")

(define hs-display (make stub:<test-display>))
(current-display hs-display)
(*default-frame-alist* (cons '(menu-bar-lines . 0) (*default-frame-alist*)))
(define hs-frame (new-frame (allocate-buffer) 24 80))

(define (overlay-summary)
  (map (lambda (o)
         (list (overlay-start o) (overlay-end o) (overlay-get o 'hs)))
       (overlays-in (point-min) (point-max))))

;;------------------------------------------------------------------
;; Hiding, showing, and the block commands
;;------------------------------------------------------------------
(test-begin "schemacs_progmodes_hideshow")
(with-temp-buffer
  (insert fixture)
  (emacs-lisp-mode)
  (hs-minor-mode 1)
  (test-assert "hs-minor-mode is on" (hs-minor-mode-variable))
  (goto-char 31)
  (test-equal "hs-block-positions finds the defun body"
    '(45 144) (hs-block-positions #t #t))
  (test-equal "hs-inside-comment-predicate is outside comments at the defun"
    #f ((hs-inside-comment-predicate)))
  (test-equal "hs-hide-block makes the code overlay and returns nil"
    #f (hs-hide-block))
  (test-equal "the overlay list has one code overlay"
    '((45 144 code)) (overlay-summary))
  (test-equal "point is restored by hs-hide-block" 31 (point))
  (test-assert "hs-already-hidden-p" (hs-already-hidden-p))
  (let ((ov (hs-overlay-at 60)))
    (test-equal "overlay invisible property is hs"
      'hs (overlay-get ov 'invisible))
    (test-equal "overlay display is an ellipsis with the help echo"
      "mouse-1: show hidden lines"
      (get-text-property 0 'help-echo (overlay-get ov 'display)))
    (test-equal "overlay display carries mouse-face highlight"
      'highlight
      (get-text-property 0 'mouse-face (overlay-get ov 'display)))
    (test-equal "overlay display has the hs-ellipsis face"
      'hs-ellipsis
      (get-text-property 0 'face (overlay-get ov 'display)))
    (test-assert "isearch integration stores procedures"
      (and (procedure? (overlay-get ov 'isearch-open-invisible))
           (procedure? (overlay-get ov 'isearch-open-invisible-temporary)))))
  (hs-show-block)
  (test-equal "hs-show-block removes the overlay" '() (overlay-summary))
  (goto-char 31)
  (hs-toggle-hiding)
  (test-equal "hs-toggle-hiding hides when shown" '((45 144 code)) (overlay-summary))
  (hs-toggle-hiding)
  (test-equal "hs-toggle-hiding shows when hidden" '() (overlay-summary)))

(with-temp-buffer
  (insert fixture)
  (emacs-lisp-mode)
  (hs-minor-mode 1)
  (goto-char 1)
  (test-equal "the comment predicate finds the two-line comment"
    '(15 30) ((hs-inside-comment-predicate)))
  (test-equal "the obsolete hs-inside-comment-p calls the predicate"
    '(15 30) (hs-inside-comment-p))
  (hs-hide-block)
  (test-equal "hs-hide-block at a comment hides the comment"
    '((15 30 comment)) (overlay-summary))
  (hs-show-all)
  (goto-char 1)
  (hs-hide-all)
  (test-equal "hs-hide-all hides comments and code"
    '((15 30 comment) (45 144 code)) (overlay-summary))
  (hs-show-all)
  (test-equal "hs-show-all removes all overlays" '() (overlay-summary))
  (goto-char 1)
  (hs-hide-level 2)
  (test-equal "hs-hide-level 2 hides the nested block"
    '((70 142 code)) (overlay-summary))
  (hs-show-all)
  (goto-char 31)
  (hs-toggle-all)
  (test-equal "hs-toggle-all first hides all blocks"
    '((15 30 comment) (45 144 code)) (overlay-summary))
  (test-assert "hs-toggle-all records its state" (hs--toggle-all-state))
  (hs-toggle-all)
  (test-equal "hs-toggle-all again shows everything" '() (overlay-summary))
  (test-assert "and clears its state" (not (hs--toggle-all-state))))

(with-temp-buffer
  (insert fixture)
  (emacs-lisp-mode)
  (hs-minor-mode 1)
  (parameterize ((*hs-hide-comments-when-hiding-all* #f))
    (goto-char 31)
    (hs-hide-all)
    (test-equal "hiding all with comments off leaves comments visible"
      '((45 144 code)) (overlay-summary)))
  (hs-show-all))

(with-temp-buffer
  (insert fixture)
  (emacs-lisp-mode)
  (hs-minor-mode 1)
  (goto-char 31)
  (hs-cycle)
  (test-equal "hs-cycle first hides the block"
    '((45 144 code)) (overlay-summary))
  (goto-char 31) (hs-cycle)
  (test-equal "hs-cycle second hides the children"
    '((60 143 code)) (overlay-summary))
  (goto-char 31) (hs-cycle)
  (test-equal "hs-cycle third shows all"
    '() (overlay-summary))
  (goto-char 31) (hs-cycle)
  (test-equal "hs-cycle fourth hides the block again"
    '((45 144 code)) (overlay-summary)))

(with-temp-buffer
  (insert fixture)
  (emacs-lisp-mode)
  (hs-minor-mode 1)
  (goto-char 31)
  (parameterize ((*hs-display-lines-hidden* #t))
    (hs-hide-block)
    (let ((ov (car (overlays-in (point-min) (point-max)))))
      (test-equal "the hidden-line count is shown"
        "[6 lines…]" (substring (overlay-get ov 'display) 0)))))

(with-temp-buffer
  (insert fixture)
  (emacs-lisp-mode)
  (hs-minor-mode 1)
  (let ((seen #f))
    (parameterize ((*hs-set-up-overlay*
                    (lambda (ov) (set! seen ov))))
      (goto-char 31)
      (hs-hide-block))
    (test-assert "hs-set-up-overlay is called with the overlay"
      (and seen (overlayp seen)))))

(test-end "schemacs_progmodes_hideshow")

;;------------------------------------------------------------------
;; The variables, API, and small commands
;;------------------------------------------------------------------
(test-begin "schemacs_progmodes_hideshow_api")

(test-equal "empty display table slot is nil"
  #f (display-table-slot (make-display-table) 'selective-display))

(test-equal "a display table's slot round-trips"
  #(97)
  (let ((dt (make-display-table)))
    (set-display-table-slot dt 'selective-display (vector (make-glyph-code 97)))
    (display-table-slot dt 'selective-display)))

(test-equal "glyph-char and glyph-face round-trip"
  (list 97 'bold #f)
  (let ((g (make-glyph-code #\a 'bold)))
    (list (glyph-char g) (glyph-face g)
          (glyph-face (make-glyph-code #\a)))))

(test-assert "a glyph for a large face id keeps a cons"
  (let ((g (make-glyph-code #\a 'default)))
    (and (integer? g) (= 97 (glyph-char g)))))

(with-temp-buffer
  (insert fixture)
  (emacs-lisp-mode)
  (hs-minor-mode 1)
  (goto-char 31)
  (test-assert "hs-get-first-block-on-line finds the block"
    (eq? 31 (hs-get-first-block-on-line)))
  (test-assert "hs-get-near-block finds a block at its heading"
    (hs-get-near-block))
  (test-assert "hs-filter returns the command when filter is true"
    (parameterize ((*hs-cycle-filter* #t))
      (eq? 'cmd (hs--filter-function 'cmd))))
  (test-assert "hs-filter returns nil when the filter is nil"
    (parameterize ((*hs-cycle-filter* #f))
      (not (hs--filter-function 'cmd))))
  (test-equal "hs-block-start-regexp default"
    "\\s(" (hs-block-start-regexp))
  (test-equal "hs-block-end-regexp default"
    "\\s)" (hs-block-end-regexp))
  (test-equal "hs-c-start-regexp is set from comment-start"
    ";" (hs-c-start-regexp)))

(with-temp-buffer
  (insert fixture)
  (emacs-lisp-mode)
  (hs-minor-mode 1)
  (let ((calls '()))
    (parameterize ((hs-minor-mode-hook
                    (list (lambda () (set! calls (cons 'hook calls))))))
      (hs-minor-mode -1)
      (hs-minor-mode 1))
    (test-equal "hs-minor-mode-hook runs on disable and enable"
      '(hook hook) calls))
  (hs-minor-mode -1))

(parameterize ((*current-frame* hs-frame) (*current-buffer* #f)
               (*hs-show-indicators* #t))
  (with-temp-buffer
    (insert fixture)
    (emacs-lisp-mode)
    (hs-minor-mode 1)
    (goto-char 1)
    ;; indicator overlays exist when enabled
    (goto-char 31)
    (hs-hide-block)
    (let ((inds (filter (lambda (o) (overlay-get o 'hs-indicator))
                        (overlays-in (point-min) (point-max)))))
      (test-assert "indicators create an hs-indicator overlay" (pair? inds)))
    (hs-minor-mode -1)
    (test-assert "turning the mode off removes the indicator overlays"
      (null? (filter (lambda (o) (overlay-get o 'hs-indicator))
                     (overlays-in (point-min) (point-max)))))))

(with-temp-buffer
  (insert "(defun f ()\n  a)\n")
  (hs-minor-mode 1)
  (test-assert "hs-minor-mode refuses modes without comment syntax"
    (not (hs-minor-mode-variable))))

(with-temp-buffer
  (insert "(defun foo ()\n  (a)\n  (b)\n  (c))\n")
  (emacs-lisp-mode)
  (hs-minor-mode 1)
  (parameterize ((*hs-indicator-type* 'fringe))
    (set!hs-indicator-type 'margin)
    (test-equal "hs-indicator-type reads the buffer-local value"
      'margin (hs-indicator-type)))
  (goto-char 1)
  (hs-hide-block)
  (test-assert "an empty block display table yields an ellipsis"
    (string? (overlay-get (car (overlays-in 1 100)) 'display))))

(with-temp-buffer
  (insert fixture)
  (emacs-lisp-mode)
  (hs-minor-mode 1)
  (goto-char 31)
  (parameterize ((*hs-isearch-open* 'code))
    (hs-hide-block)
    (let ((ov (car (overlays-in (point-min) (point-max)))))
      (hs-isearch-show-temporary ov #f)
      (test-equal "hs-isearch-show-temporary sets the headline"
        "(defun foo (a)" hs-headline)
      (test-equal "and makes the overlay visible temporarily"
        #f (overlay-get ov 'invisible))
      (test-equal "saving the display string"
        #f (overlay-get ov 'display))
      (hs-isearch-show-temporary ov #t)
      (test-equal "hiding it again restores the display string"
        "…" (overlay-get ov 'display))
      (test-equal "and its invisible property"
        'hs (overlay-get ov 'invisible))
      (test-assert "and clears hs-headline" (not hs-headline))
      (hs-isearch-show ov)
      (test-assert "hs-isearch-show deletes the overlay and clears the headline"
        (and (null? (overlays-in (point-min) (point-max)))
             (not hs-headline))))))

(test-end "schemacs_progmodes_hideshow_api")

;;------------------------------------------------------------------
;; `hs-indentation-mode' and line movement over hidden lines
;;------------------------------------------------------------------
(test-begin "schemacs_progmodes_hideshow_indent")

(with-temp-buffer
  (insert "(defun foo ()\n  (let ((x 1))\n    x))\n")
  (emacs-lisp-mode)
  (test-equal "before enabling: default start regexp"
    "\\s(" (hs-block-start-regexp))
  (hs-indentation-mode 1)
  (test-assert "hs-indentation-mode is enabled" (hs-indentation-mode-variable))
  (test-assert "enabling changes the start regexp"
    (not (equal? "\\s(" (hs-block-start-regexp))))
  (hs-indentation-mode -1)
  (test-assert "disabling restores the mode flag"
    (not (hs-indentation-mode-variable)))
  (test-equal "disabling restores the block variables"
    "\\s(" (hs-block-start-regexp)))

(with-temp-buffer
  (insert "(defun foo ()\n  (message \"hi\")\n  (let ((x 1))\n    x))\n")
  (emacs-lisp-mode)
  (hs-minor-mode 1)
  (goto-char 1)
  (hs-hide-block)
  (goto-char 1)
  (line-move-1 1 #f)
  (test-equal "line-move-1 skips the hidden lines" '(55 5)
    (list (point) (line-number-at-pos)))
  (line-move-1 -1 #f)
  (test-equal "and comes back to the first visible line" '(1 1)
    (list (point) (line-number-at-pos))))

(test-end "schemacs_progmodes_hideshow_indent")

;;------------------------------------------------------------------
;; The C-mode fixture from hideshow-tests.el (`c-mode' with braces and
;; block comments) - the same hidden text Emacs produces.
;;------------------------------------------------------------------
(test-begin "schemacs_progmodes_hideshow_c")

(define c-contents
  "
/*
   Comments
*/

int
main()
{
  sub();
}

void
sub()
{
  printf(\"Hello\\n\");
}
")

(define (visible-string)
  "Buffer text with invisible characters removed, as the Emacs test helper
answers."
  (let loop ((p (point-min)) (acc '()))
    (if (>= p (point-max))
        (list->string (reverse acc))
        (loop (+ p 1)
              (if (invisible-p p) acc (cons (char-after p) acc))))))

(with-temp-buffer
  (c-mode)
  (hs-minor-mode 1)
  (insert "
int
main()
{
  printf(\"Hello\\n\");
}
")
  (goto-char (point-min))
  (search-forward "printf")
  (test-equal "C mode hs-block-positions at the printf paren matches Emacs"
    '(35 33) (hs-block-positions #t #t))
  (hs-hide-block)
  (test-equal "hs-hide-block hides the function body in C mode"
    '((14 36 code)) (overlay-summary))
  (hs-show-block)
  (test-equal "and showing it removes the overlay" '() (overlay-summary)))

(with-temp-buffer
  (c-mode)
  (hs-minor-mode 1)
  (insert c-contents)
  (goto-char (point-min))
  (hs-hide-all)
  (test-equal "hs-hide-all in C mode hides braces and comments"
    "
/*

int
main()
{}

void
sub()
{}
"
    (visible-string))
  (hs-show-all)
  (test-equal "and showing restores the whole text"
    c-contents (visible-string)))

(with-temp-buffer
  (c-mode)
  (hs-minor-mode 1)
  (insert c-contents)
  (goto-char (point-min))
  (parameterize ((*hs-hide-comments-when-hiding-all* #f))
    (hs-hide-all))
  (test-equal "with comments off the block comment stays visible"
    "
/*
   Comments
*/

int
main()
{}

void
sub()
{}
"
    (visible-string)))

(with-temp-buffer
  (c-mode) (hs-minor-mode 1)
  (insert "
/*
   Comments
*/

\"String\"

int
main(int argc, char **argv)
{
  if (argc > 1) {
    printf(\"Hello\\n\");
  }
}
")
  (goto-char (point-min))
  (hs-hide-level 1)
  (test-equal "hs-hide-level 1 hides nested C blocks"
    "
/*
   Comments
*/

\"String\"

int
main(int argc, char **argv)
{
  if (argc > 1) {}
}
"
    (visible-string)))

(with-temp-buffer
  (c-mode) (hs-minor-mode 1)
  (insert "
(defun test1 ())

(defun test2
")
  (goto-char (point-min))
  (search-forward "test1") (beginning-of-line)
  (test-assert "balanced block has positions" (hs-block-positions))
  (goto-char (point-min))
  (search-forward "test2") (beginning-of-line)
  (test-equal "unbalanced block's positions are nil" #f (hs-block-positions)))

(test-end "schemacs_progmodes_hideshow_c")
