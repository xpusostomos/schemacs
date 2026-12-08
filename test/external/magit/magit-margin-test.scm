;; Tests for `(schemacs external magit magit-margin)' - the right margin
;; settings, the commands that change them, the window-margin walk, the
;; margin overlay and the age formatter.
;;
;; Every expectation was measured on Emacs 31.1 with Magit 4.7.2 first.
;; Nil is `#f' here (this tree's data convention), so a margin option
;; whose third element is the width calculator is `(t age
;; magit-log-margin-width #f 20)'.
;;--------------------------------------------------------------

(import
 (scheme base)
 (only (srfi 64) test-assert test-equal test-begin test-end)
 (only (schemacs external magit magit-margin)
       magit--age magit--age-spec magit-log-margin--custom-type
       magit-make-margin-overlay magit-maybe-make-margin-overlay
       magit--right-margin-option magit--right-margin-config
       magit--right-margin-active magit-set-buffer-margins
       magit-toggle-margin magit-cycle-margin-style
       magit-toggle-margin-details magit-margin-set-variable)
 ;; `magit-log-margin-width' and the shortstat switch are magit-log's
 ;; now (their Emacs file); magit-log imports this library.
 (only (schemacs external magit magit-log)
       magit-log-margin-width magit-log-margin-show-shortstat)
 (only (schemacs external magit magit-section)
       magit-section magit-insert-section--current)
 (only (schemacs external magit magit-base) magit-unpulled-section)
 (only (schemacs external magit magit-mode) *magit-save-repository-buffers*)
 ;; For its load-time seam installs: `magit-refresh' reaches Git
 ;; through them when a matching buffer exists.
 (schemacs external magit magit-process)
 (only (schemacs custom) define-custom)
 (only (schemacs core eieio) make-instance)
 (only (schemacs buffer)
       allocate-buffer *current-buffer* current-buffer set!major-mode
       set-buffer-local-value! overlays-in overlay-get overlay-start
       overlay-end)
 (only (schemacs editfns) insert goto-char)
 (only (schemacs textprop) get-text-property)
 (only (schemacs fns) substring-no-properties)
 (only (schemacs timefns) float-time))

;; A stand-in for the option `magit-status-mode' names; magit-status.el
;; is not ported. The default is the shape its defcustom has.
(define-custom magit-status-margin '(t age magit-log-margin-width #f 20)
  "Information Magit displays in the margin of magit-status-mode buffers."
  :type 'sexp
  :group 'magit-margin)

(define (s-ago secs)
  (number->string (exact (round (- (float-time) secs)))))

(define (in-margin-buffer mode thunk)
  (parameterize ((*current-buffer* (allocate-buffer)))
    (set!major-mode mode (*current-buffer*))
    (thunk)))

(test-begin "schemacs_external_magit_margin")

;;----------------------------------------------------------------------
;; The age spec and the custom type - Emacs's own data
;;----------------------------------------------------------------------
(test-equal "the age units are Emacs's"
  '((89 "year" "years" 31556952)
    (77 "month" "months" 2629746)
    (119 "week" "weeks" 604800)
    (100 "day" "days" 86400)
    (104 "hour" "hours" 3600)
    (109 "minute" "minutes" 60)
    (115 "second" "seconds" 1))
  magit--age-spec)
(test-equal "the log margin's custom type is Emacs's"
  '(list (boolean :tag "Show margin initially")
         (choice :tag "Show committer"
                 (string :tag "date using time-format" "%Y-%m-%d %H:%M ")
                 (const :tag "date's age" age)
                 (const :tag "date's age (abbreviated)" age-abbreviated))
         (const :tag "Calculate width using magit-log-margin-width"
                magit-log-margin-width)
         (boolean :tag "Show author name by default")
         (integer :tag "Show author name using width"))
  magit-log-margin--custom-type)

;;----------------------------------------------------------------------
;; The width calculator - Emacs: 11 4 17 22
;;----------------------------------------------------------------------
(test-equal "the widths are Emacs's"
  '(11 4 17 22)
  (list (magit-log-margin-width 'age #f 20)
        (magit-log-margin-width 'age-abbreviated #f 20)
        (magit-log-margin-width "%Y-%m-%d %H:%M " #f 20)
        (magit-log-margin-width 'age #t 10)))
(test-equal "shortstat is off by default"
  #f (magit-log-margin-show-shortstat))

;;----------------------------------------------------------------------
;; Ages - Emacs: (5 "seconds"), (2 "hours"), (3 "days"),
;; (1 "month"), (1 "year")
;;----------------------------------------------------------------------
(test-equal "ages read as Emacs draws them"
  '((5 "seconds") (2 "hours") (3 "days") (1 "month") (1 "year"))
  (list (magit--age (s-ago 5))
        (magit--age (s-ago 7200))
        (magit--age (s-ago (* 3 86400)))
        (magit--age (s-ago (* 40 86400)))
        (magit--age (s-ago (* 400 86400)))))
(test-equal "abbreviated ages are the character codes"
  '((5 115) (2 104) (1 89))
  (list (magit--age (s-ago 5) #t)
        (magit--age (s-ago 7200) #t)
        (magit--age (s-ago (* 400 86400)) #t)))

;;----------------------------------------------------------------------
;; The margin overlay - Emacs: ("o" 2 4 ((margin right-margin) "hello") t)
;;----------------------------------------------------------------------
(parameterize ((*current-buffer* (allocate-buffer)))
  (insert "aaa\nbbb\n")
  (goto-char 1)
  (magit-make-margin-overlay "hello")
  (let* ((o (car (overlays-in 1 5)))
         (bs (overlay-get o 'before-string)))
    (test-equal "the overlay holds the display string"
      (list "o" 2 4 '((margin right-margin) "hello") #t)
      (list (substring-no-properties bs)
            (overlay-start o) (overlay-end o)
            (get-text-property 0 'display bs)
            (overlay-get o 'evaporate)))))

;; `magit-maybe-make-margin-overlay' only acts for a section of the
;; registered class - a base `magit-section' typed `unpulled' matches
;; nothing in Emacs either.
(parameterize ((*current-buffer* (allocate-buffer)))
  (insert "aaa\nbbb\n")
  (goto-char 1)
  (set-buffer-local-value! (current-buffer) 'magit-insert-section--current
                           (make-instance 'magit-unpulled-section))
  (magit-maybe-make-margin-overlay)
  (test-equal "a matching section gets the margin overlay"
    1 (length (overlays-in 1 4)))
  (set-buffer-local-value! (current-buffer) 'magit-insert-section--current
                           (make-instance 'magit-section ':type 'nonsense))
  (magit-maybe-make-margin-overlay)
  (test-equal "a section that matches nothing does not"
    1 (length (overlays-in 1 4))))

;;----------------------------------------------------------------------
;; The option a major mode names
;;----------------------------------------------------------------------
(in-margin-buffer 'magit-status-mode
                  (lambda ()
                    (test-equal "magit-status-mode names magit-status-margin"
                      'magit-status-margin (magit--right-margin-option))))
(in-margin-buffer 'magit-log-mode
                  (lambda ()
                    (test-equal "magit-log-mode names magit-log-margin"
                      'magit-log-margin (magit--right-margin-option))))
(in-margin-buffer 'fundamental-mode
                  (lambda ()
                    (test-equal "an unsupported mode names nothing"
                      #f (magit--right-margin-option))))

;;----------------------------------------------------------------------
;; The command sequence, as Emacs answers it:
;; (t age 11 #f 20) t -> (#f age 11 #f 20) #f ->
;; (#f age-abbreviated 4 #f 20) -> (#f age-abbreviated 25 #t 20)
;;----------------------------------------------------------------------
(in-margin-buffer
 'magit-status-mode
 (lambda ()
   (magit-set-buffer-margins #t)
   (test-equal "turning the margin on takes the option's default"
     '((t age 11 #f 20) t)
     (list (magit--right-margin-config) (magit--right-margin-active)))
   (magit-toggle-margin)
   (test-equal "toggling hides it"
     '((#f age 11 #f 20) #f)
     (list (magit--right-margin-config) (magit--right-margin-active)))
   (magit-cycle-margin-style)
   (test-equal "cycling the style recomputes the width"
     '(#f age-abbreviated 4 #f 20)
     (magit--right-margin-config))
   (magit-toggle-margin-details)
   (test-equal "toggling details widens the margin"
     '(#f age-abbreviated 25 #t 20)
     (magit--right-margin-config))))

;;----------------------------------------------------------------------
;; `magit-margin-set-variable' sets the option's value
;;----------------------------------------------------------------------
(parameterize ((*magit-save-repository-buffers* #f))
  (in-margin-buffer
   'fundamental-mode
   (lambda ()
     (magit-margin-set-variable 'fundamental-mode
                                'magit-status-margin
                                '(t age magit-log-margin-width #f 10))
     (test-equal "the option takes the new value"
       '(t age magit-log-margin-width #f 10)
       (magit-status-margin)))))

(test-end "schemacs_external_magit_margin")
