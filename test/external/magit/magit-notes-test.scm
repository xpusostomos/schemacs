;; Tests for `(schemacs external magit magit-notes)': the prefix's
;; layout, `magit-notes-merging-p', the single-ref reader and its
;; arguments, and the command registrations.
;;
;; Every expectation was measured on Emacs 31.1 with Magit 4.7.2 first.
;; `magit-notes-read-refs' reads with `completing-read-multiple' (crm),
;; driven here through a scripted `<test-display>'.
;;--------------------------------------------------------------
(import
 (scheme base)
 (only (guile) parameterize)
 (only (srfi 64) test-assert test-equal test-begin test-end)
 (only (oop goops) make)
 (only (schemacs test-display) <test-display> test-display-script
       set!test-display-script)
 (only (schemacs dispnew) current-display)
 (only (schemacs buffer) allocate-buffer *current-buffer*
       set!buffer-default-directory)
 (only (schemacs frame) new-frame *current-frame* *frame-list*
       *echo-area-buffer* frame-selected-window set-window-buffer!)
 (only (schemacs files) make-temp-file make-directory)
 (only (schemacs callproc) call-process)
 (only (schemacs fns) plist-get)
 (only (schemacs command) command-record-named)
 (only (schemacs character) kbd)
 (only (schemacs keyboard) *unread-command-events*)
 (only (schemacs transient) transient--get-children)
 (only (schemacs external magit magit-git) magit-set)
 (only (schemacs external magit magit-base)
       magit-completing-read-function)
 (only (schemacs external magit magit-notes)
       magit-notes-merging-p magit-notes-read-ref magit-notes-read-refs))

;;--------------------------------------------------------------
;; The fixture: one commit, no notes.
;;--------------------------------------------------------------
(define %repo (string-append (make-temp-file "magit-notes-test" #t) "/"))

(define (sh . args)
  (apply call-process "git" #f #f #f args))

(parameterize ((*current-buffer* (allocate-buffer)))
  (set!buffer-default-directory (*current-buffer*) %repo)
  (sh "init" "-q" "-b" "main")
  (sh "config" "user.email" "t@e")
  (sh "config" "user.name" "T"))

(define %buffer (allocate-buffer))
(define %test-display (make <test-display>))
(define %frame (parameterize ((current-display %test-display))
                 (new-frame %buffer 24 80)))

(define (child c)
  (cond ((vector? c) 'group)
        ((pair? c) (plist-get (cdr c) ':key))
        (else '?)))

(define (top-group top)
  (list (plist-get (vector-ref top 1) ':description)
        (map child (vector-ref top 2))))

;; The rest of `magit-builtin-completing-read' is
;; (PREDICATE REQUIRE-MATCH INITIAL HISTORY DEFAULT); the stub answers
;; ANSWER and records the two that matter.
(define (opt lst n)
  (do ((r lst (cdr r)) (i 0 (+ i 1))) ((or (null? r) (= i n)) (and (pair? r) (car r)))))

(define (with-answer answer record thunk)
  (parameterize ((magit-completing-read-function
                  (lambda (prompt collection . rest)
                    (record (opt rest 2) (opt rest 3))
                    answer)))
    (thunk)))

(define (with-recorder answer)
  (let ((seen #f))
    (with-answer answer
                 (lambda (initial history) (set! seen (list initial history)))
                 (lambda () (magit-notes-read-ref "P" #f 'h)))
    seen))

(test-begin "schemacs_external_magit_magit_notes")

(parameterize ((*current-frame* %frame) (*frame-list* (list %frame))
               (*current-buffer* %buffer) (*echo-area-buffer* #f))
  (set-window-buffer! (frame-selected-window %frame) %buffer)
  (set!buffer-default-directory %buffer %repo)

  ;;------------------------------------------------------------
  ;; The prefix's layout
  ;;------------------------------------------------------------
  (test-equal "the notes prefix's seven groups"
    '(("Configure local settings" ("c" "d"))
      ("Configure global settings" ("C" "D"))
      ("Arguments for prune" ("-n"))
      ("Arguments for edit and remove" (#f))
      ("Arguments for merge" (#f))
      ("Actions" ("T" "r" "m" "p"))
      ("Actions" ("c" "a")))
    (map top-group (transient--get-children 'magit-notes)))

  ;;------------------------------------------------------------
  ;; The in-progress predicate
  ;;------------------------------------------------------------
  (test-equal "not merging in a clean repository"
    #f
    (magit-notes-merging-p))

  (test-assert "merging once NOTES_MERGE_WORKTREE holds a file"
    (begin
      (make-directory (string-append %repo ".git/NOTES_MERGE_WORKTREE") #t)
      (call-with-output-file
          (string-append %repo ".git/NOTES_MERGE_WORKTREE/abcd1234")
        (lambda (port) (display "note\n" port)))
      (magit-notes-merging-p)))

  (test-equal "a NOTES_MERGE_WORKTREE with only dot files is not merging"
    #f
    (begin
      (delete-file (string-append %repo ".git/NOTES_MERGE_WORKTREE/abcd1234"))
      (call-with-output-file
          (string-append %repo ".git/NOTES_MERGE_WORKTREE/.gitkeep")
        (lambda (port) (display "" port)))
      (magit-notes-merging-p)))

  ;;------------------------------------------------------------
  ;; The single-ref reader
  ;;------------------------------------------------------------
  (test-equal "a bare ref name gets the notes namespace"
    "refs/notes/myref"
    (with-answer "myref" (lambda (i h) i)
                 (lambda () (magit-notes-read-ref "P"))))

  (test-equal "a full ref name is answered as it stands"
    "refs/x"
    (with-answer "refs/x" (lambda (i h) i)
                 (lambda () (magit-notes-read-ref "P"))))

  (test-equal "the initial input is core.notesRef"
    '("foo" h)
    (begin
      (magit-set "foo" "core.notesRef")
      (with-recorder "r")))

  (test-equal "a refs/notes/ core.notesRef is offered without the prefix"
    '("bar" h)
    (begin
      (magit-set "refs/notes/bar" "core.notesRef")
      (with-recorder "r")))

  (test-equal "the history argument reaches the reader"
    '("bar" h)
    (let ((seen #f))
      (parameterize ((magit-completing-read-function
                      (lambda (prompt collection . rest)
                        (set! seen (list (opt rest 2) (opt rest 3)))
                        "r")))
        (magit-notes-read-ref "P" #f 'h)
        seen)))

  (test-equal '("refs/notes/myref")
    (parameterize ((current-display %test-display)
                   (*current-frame* %frame)
                   (*frame-list* (list %frame))
                   (*echo-area-buffer* #f)
                   (*unread-command-events* '()))
      (set! (test-display-script %test-display)
            (list #\m #\y #\r #\e #\f (vector-ref (kbd "RET") 0)))
      (magit-notes-read-refs "P")))

  ;;------------------------------------------------------------
  ;; The commands are registered
  ;;------------------------------------------------------------
  (test-assert "every command the prefix names is a command"
    (and (command-record-named "magit-notes-edit")
         (command-record-named "magit-notes-remove")
         (command-record-named "magit-notes-merge")
         (command-record-named "magit-notes-prune"))))

(test-end "schemacs_external_magit_magit_notes")
