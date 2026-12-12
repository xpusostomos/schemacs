(import
 (scheme base)
 (scheme char)
 (only (srfi 64) test-assert test-equal test-begin test-end)
 (only (guile) setvbuf format)
 (only (schemacs character) kbd)
 (prefix (schemacs keymap) km:)
 (only (oop goops) make)
 (only (schemacs core crm)
       *crm-separator* crm-local-completion-map crm-local-must-match-map
       *crm-prompt* *crm-completion-table* crm--collection-fn
       crm--current-element crm-complete crm-complete-word
       crm-completion-help crm-complete-and-exit
       completing-read-multiple)
 (only (schemacs frame)
       *current-frame* *echo-area-buffer* *frame-list* new-frame
       set-window-buffer! frame-selected-window *default-frame-alist*)
 (only (schemacs buffer)
       allocate-buffer *buffer-list* *current-buffer* with-current-buffer)
 (only (schemacs editfns) insert goto-char point point-max)
 (only (schemacs textprop) get-text-property)
 (only (schemacs format-spec) format-spec)
 (only (schemacs test-display) <test-display> test-display-script)
 (only (schemacs dispnew) current-display)
 (only (schemacs keyboard) *unread-command-events*)
 (only (schemacs minibuffer) minibuffer-local-completion-map))

;; Unbuffered output, so a run that hangs shows where it got to.
(setvbuf (current-output-port) 'none)

;; `crm.el` (`lisp/emacs-lisp/crm.el') is `completing-read' plus a
;; per-element completion on the region around point. The pure functions'
;; expectations below are Emacs 31.1's own answers
;; (`emacs -Q --batch', `(require 'crm)'), and the end-to-end one drives
;; the real minibuffer read through a `<test-display>`.

(define *display* (make <test-display>))
(current-display *display*)
(*default-frame-alist* (cons '(menu-bar-lines . 0) (*default-frame-alist*)))

(define (with-crm-frame script thunk)
  ;; A frame, a scratch buffer, a script for the reads, and the editor's
  ;; per-read state fresh.
  (let* ((ed (allocate-buffer))
         (frame (new-frame ed 24 80)))
    (parameterize ((*frame-list* (list frame))
                   (*current-frame* frame)
                   (*echo-area-buffer* #f)
                   (*buffer-list* '())
                   (*current-buffer* #f)
                   (*unread-command-events* '()))
      (set-window-buffer! (frame-selected-window frame) ed)
      (*current-buffer* ed)
      (set! (test-display-script *display*) script)
      (thunk frame ed))))

(test-begin "schemacs_core_crm")

;; The separator is Emacs's, with the two text properties the prompt
;; formatter reads.
(test-equal (list "[ \t]*,[ \t]*" "," "comma-separated list")
  (list (*crm-separator*)
        (get-text-property 0 'separator (*crm-separator*))
        (get-text-property 0 'description (*crm-separator*))))

;; `crm--collection-fn' completes the element after the last separator
;; and leaves everything before it alone - Emacs 31.1's four answers.
(test-equal '("app,banana" ("banana") #f "ap")
  (parameterize ((*crm-completion-table*
                  (list "apple" "banana" "apricot")))
    (list (crm--collection-fn "app,ba" #f #f)
          (crm--collection-fn "app,ba" #f #t)
          (crm--collection-fn "app,ban" #f 'lambda)
          (crm--collection-fn "ap" #f #f))))

;; The prompt is `crm-prompt' formatted by `format-spec' with the
;; separator's description and the original prompt.
(test-equal "[comma-separated list] Pick: "
  (format-spec (*crm-prompt*)
               (list (cons #\s ",")
                     (cons #\d "comma-separated list")
                     (cons #\p "Pick: "))))

;; Where the current element begins and ends: after the last separator
;; before point, and before the first one after it. "ap,ba" with point on
;; the `b' is (4 . 6); after a trailing comma the element after it is the
;; same (4 . 6), because that comma is at (point-max) and point 5 is still
;; in "ba".
(test-equal '(4 6 4 6)
  (let ((ed (allocate-buffer)))
    (parameterize ((*current-buffer* ed))
      (with-current-buffer ed
        (insert "ap,ba")
        (goto-char 4)
        (let ((first (crm--current-element)))
          (goto-char (point-max))
          (insert ",")
          (goto-char 5)
          (let ((second (crm--current-element)))
            (list (car first) (cdr first) (car second) (cdr second))))))))

;; The two crm maps remap the completion commands, and their parents are
;; the minibuffer maps `completing-read' would otherwise use.
(test-equal (list #t #t #t #t)
  (list (km:keymapp crm-local-completion-map)
        (eq? (km:%keymap-lookup crm-local-completion-map
                                (vector 'remap 'minibuffer-complete))
             crm-complete)
        (eq? (km:%keymap-lookup crm-local-must-match-map
                                (vector 'remap 'minibuffer-complete-and-exit))
             crm-complete-and-exit)
        (eq? (km:keymap-parent crm-local-completion-map)
             minibuffer-local-completion-map)))

;; End to end: "ap TAB , b TAB RET" completes each element on its own,
;; and the answer is the two completed strings - the separator is not
;; part of either and empty elements would be dropped.
(test-equal '("apple" "banana")
  (with-crm-frame
   (list #\a #\p #\p (vector-ref (kbd "TAB") 0)
         #\, #\b (vector-ref (kbd "TAB") 0)
         (vector-ref (kbd "RET") 0))
   (lambda (frame ed)
     (completing-read-multiple "Pick: "
                               (list "apple" "banana" "apricot")))))

;; A trailing separator yields no empty element: `split-string' with
;; OMIT-NULLS is the C's last line.
(test-equal '("apple" "banana")
  (with-crm-frame
   (list #\a #\p #\p (vector-ref (kbd "TAB") 0)
         #\, #\b #\a #\n #\a #\n #\a #\,
         (vector-ref (kbd "RET") 0))
   (lambda (frame ed)
     (completing-read-multiple "Pick: "
                               (list "apple" "banana" "apricot")))))

;; RET in a `require-match' crm read is `crm-complete-and-exit' (the
;; must-match map remaps it), which hands `completion-complete-and-exit`
;; a *marker* END - Emacs's arithmetic coerces it, Scheme's `=` did not.
;; "app TAB RET" completes the element and exits with the completed name.
(test-equal '("apple")
  (with-crm-frame
   (list #\a #\p #\p (vector-ref (kbd "TAB") 0)
         (vector-ref (kbd "RET") 0))
   (lambda (frame ed)
     (completing-read-multiple "Pick: "
                               (list "apple" "banana" "apricot")
                               #f #t))))

(test-end "schemacs_core_crm")
