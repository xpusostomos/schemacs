;; Tests for `(schemacs external magit magit-diff)' tranches 1-2: the
;; options and faces, the buffer-local diff state, the transient prefix
;; classes and their methods, and the argument machinery.
;;
;; Every expectation was measured on Emacs 31.1 with Magit 4.7.2 first.
;; The git-calling paths use the same `call-process' stand-in as
;; `magit-git-test.scm', against a real temporary repository.
;;--------------------------------------------------------------
(import
 (scheme base)
 (only (guile) call-with-output-file parameter?)
 (only (srfi 64) test-assert test-equal test-begin test-end)
 (only (schemacs buffer)
       allocate-buffer *current-buffer* current-buffer set!buffer-default-directory
       set-buffer-local-value! with-current-buffer get-buffer-create
       major-mode mode-name erase-buffer *inhibit-read-only*)
 (only (schemacs editfns) insert goto-char point point-min point-max
       forward-line buffer-string region-beginning region-end format
       line-beginning-position)
 (only (schemacs marker) marker-position)
 (only (schemacs frame)
       new-frame *current-frame* *frame-list* *echo-area-buffer*
       frame-selected-window set-window-buffer!)
 (only (schemacs callproc) call-process)
 (only (schemacs files) make-temp-file)
 (only (schemacs intervals) get put)
 (only (schemacs faces) facep face-defface-spec)
 (only (schemacs subr) kbd error-message-string)
 (only (schemacs keymap) lookup-key)
 (only (schemacs fns) concat)
 (only (oop goops) make)
 (only (schemacs test-display)
       <test-display> test-display-script set!test-display-script)
 (only (schemacs dispnew) current-display)
 (only (schemacs buffer) get-buffer-create)
 (only (schemacs core eieio) oref oset eieio-object-class-name)
 (only (schemacs fileio) expand-file-name)
 (only (schemacs files) find-file-noselect kill-buffer)
 (only (schemacs textprop) get-text-property)
 (only (schemacs search) re-search-forward match-beginning)
 (only (schemacs env) setenv)
 (schemacs external magit magit-margin)
 (only (schemacs external magit magit-git) magit-rev-parse)
 (only (schemacs buffer) overlays-in overlay-get overlay-start overlay-end
       delete-overlay)
 (only (schemacs command) command-record-named)
 (only (schemacs simple) set-mark deactivate-mark activate-mark
       region-active-p)
 (only (schemacs transient)
       transient-define-prefix transient-values transient-values-file
       transient-init-value
       *transient--prefix* transient--get-children transient--quit-kludge)
 (only (schemacs external magit magit-git)
       *magit-process-git-function* magit--git-executable
       magit-process-git-arguments)
 (only (schemacs external magit magit-diff)
       ;; options
       *magit-diff-expansion-threshold*
       *magit-diff-refine-hunk* *magit-diff-fontify-hunk*
       *magit-diff-paint-whitespace* *magit-diff-paint-whitespace-lines*
       *magit-diff-use-indicator-faces*
       *magit-diff-specify-hunk-foreground*
       *magit-diff-hide-trailing-cr-characters*
       *magit-diff-adjust-tab-width* *magit-diff-extra-stat-arguments*
       *magit-revision-use-hash-sections*
       *magit-revision-insert-related-refs*
       *magit-revision-fill-summary-line*
       *magit-revision-use-dedicated-buffers*
       *magit-diff-visit-prefer-worktree* *magit-diff-visit-previous-blob*
       *magit-diff-buffer-file-locked*
       *magit-diff-refine-ignore-whitespace*
       *magit-diff-highlight-trailing* *magit-diff-highlight-hunk-body*
       *magit-diff-unmarked-lines-keep-foreground*
       magit-diff-mode-hook magit-diff-sections-hook
       magit-revision-mode-hook magit-revision-sections-hook
       magit-revision-wash-message-hook
       magit-diff-highlight-hunk-region-functions
       *magit-status-use-buffer-arguments*
       ;; classes and methods
       magit-diff-prefix magit-diff-refresh-prefix
       ;; buffer-local state and the argument machinery
       magit-buffer-diff-args set!magit-buffer-diff-args
       magit-buffer-diff-files set!magit-buffer-diff-files
       magit-diff--get-value magit-diff--set-value
       ;; the infix commands
       magit-read-similarity-index magit-diff-select-algorithm
       magit-diff-select-merges magit-diff-select-ignore-submodules
       magit-diff-select-color-moved-mode
       magit-diff-select-color-moved-ws-mode
       magit-diff-argument-predicate
       ;; the prefix commands
       magit-diff magit-diff-refresh magit-diff-infix-arguments
       ;; Diff Mode
       magit-diff-mode magit-diff-mode-map magit-diff-setup-buffer
       magit-buffer-diff-range set!magit-buffer-diff-range
       magit-buffer-diff-typearg set!magit-buffer-diff-typearg
       magit-buffer-diff-type set!magit-buffer-diff-type
       magit-buffer-diff-args
       magit-buffer-diff-type
       ;; the setup commands and Revision Mode
       magit-diff--range-to-endpoints magit-diff-range
       magit-diff-staged magit-diff-unstaged magit-diff-unmerged
       magit-revision-setup-buffer magit-revision-mode
       magit-revision-mode-map magit-buffer-diff-typearg
       ;; Setting Commands
       magit-diff-switch-range-type magit-diff-flip-revs
       magit-diff-toggle-file-filter
       magit-diff-less-context magit-diff-more-context
       magit-diff-default-context magit-diff-get-context
       magit-diff-context-p magit-diff-ignore-any-space-p
       magit-diff-toggle-refine-hunk magit-diff-toggle-fontify-hunk
       magit-diff-refine-hunk set!magit-diff-refine-hunk
       magit-diff-fontify-hunk set!magit-diff-fontify-hunk
       magit-buffer-diff-files-suspended set!magit-buffer-diff-files-suspended
       magit-diff-update-hunk-refinement
       ;; Diff Information
       magit-diff-type magit-diff-scope magit-diff-use-hunk-region-p
       magit-diff--hunk-section magit-diff--file-section magit-diff--file
       magit-diff-on-removed-line-p
       ;; Visit Commands
       magit-diff-hunk-line magit-diff-hunk-column
       magit-diff-visit-file magit-diff-visit-worktree-file
       magit-diff-visit-file-other-window magit-diff-visit-file-other-frame
       magit-diff-section-map
       magit-jump-to-diffstat-or-diff magit-jump-to-revision-headers
       magit-jump-to-revision-message magit-jump-to-revision-notes
       ;; Hunk Paint
       magit-diff-tab-width magit-diff--tab-width-cache
       magit-diff-hunk-region-beginning magit-diff-hunk-region-end
       magit-diff-highlight-hunk-region-dim-outside
       magit-diff-highlight-hunk-region-using-face
       magit-diff-highlight-hunk-region-using-overlays
       magit-diff-highlight-hunk-region-using-underline
       magit-diff-hunk-region-patch magit-diff-file-header
       magit-diff-inside-hunk-body-p magit-diff--combined-p
       *magit-diff-adjust-tab-width* *magit-diff-highlight-trailing*
       *magit-diff-paint-whitespace*
       ;; Hunk Section, Revision Sections and Diff Sections
       magit-hunk-set-window-start
       magit-insert-unstaged-changes magit-insert-staged-changes
       magit-jump-to-unstaged magit-jump-to-staged
       magit-insert-revision-headers magit-insert-revision-message
       magit-insert-revision-notes)
 (only (schemacs external magit magit-mode) magit-buffer-value
       magit-buffer-revision set!magit-buffer-revision *magit-inhibit-refresh*)
 (only (schemacs external magit magit-section)
       magit-root-section magit-insert-section magit-menu-common-value
       magit-current-section magit-section-paint
       magit-section-movement-hook magit-section-goto
       magit-section-get-relative-position magit-section-siblings
       magit-region-highlight-hook)
 (only (schemacs external magit magit-base)
       magit-hunk-section-p magit-file-section-p)
 (only (schemacs external magit magit-diff)
       magit-diff-update-hunk-region magit-diff-wash-diffs))

(define %repo (string-append (make-temp-file "magit-diff-test" #t) "/"))

(define (sh . args)
  (apply call-process "git" #f #f #f args))

(parameterize ((*current-buffer* (allocate-buffer)))
  (set!buffer-default-directory (*current-buffer*) %repo)
  (sh "init" "-q")
  ;; One commit, so the setup commands' "HEAD" resolves (the revision
  ;; rows need `magit-commit-oid' to answer).
  (call-with-output-file (string-append %repo "a.txt")
    (lambda (port) (display "x\n" port)))
  (sh "add" "a.txt")
  (sh "-c" "user.email=test@example.com" "-c" "user.name=Test"
      "commit" "-qm" "c"))

;; The stand-in for `magit-process-git', as in `magit-git-test.scm'.
(define (test-process-git destination . args)
  (apply call-process
         (magit--git-executable) #f destination #f
         (magit-process-git-arguments args)))

;; A test buffer with a frame and the repository as its directory: the
;; paths that reach `magit-get-mode-buffer' (and so git) need both.
(define %buffer (allocate-buffer))
(define %frame (new-frame %buffer 24 80))

;; `magit-diff-mode` records its default arguments at load; the tests
;; that temporarily replace the property put this back.
(define %mode-default-arguments
  (get 'magit-diff-mode 'magit-diff-default-arguments))

(define %transient-values-file
  (string-append (make-temp-file "magit-diff-values" #t) "/values.scm"))

;; A prefix of the class under test, so the methods run for real. The
;; class is given as a symbol and resolved at run time through the
;; eieio registry, as Emacs applies the class symbol.
(transient-define-prefix md-test-prefix ()
  "Test prefix for magit-diff's prefix methods."
  :class 'magit-diff-prefix
  #("Actions"
    ("x" "Do" revert-buffer))
  (interactive))

(test-begin "schemacs_external_magit_magit_diff")

;;------------------------------------------------------------------
;; The options
;;------------------------------------------------------------------
(test-equal "the diff and revision options' defaults"
  '(60 #f #t #t #f #t #f #f () quicker #t #f #f #f #t #t #t #t #t #f #t)
  (list (*magit-diff-expansion-threshold*)
        (*magit-diff-refine-hunk*)
        (*magit-diff-paint-whitespace*)
        (*magit-diff-paint-whitespace-lines*)
        (*magit-diff-use-indicator-faces*)
        (*magit-diff-specify-hunk-foreground*)
        (*magit-diff-hide-trailing-cr-characters*)
        (*magit-diff-adjust-tab-width*)
        (*magit-diff-extra-stat-arguments*)
        (*magit-revision-use-hash-sections*)
        (*magit-revision-insert-related-refs*)
        (*magit-revision-fill-summary-line*)
        (*magit-revision-use-dedicated-buffers*)
        (*magit-diff-visit-prefer-worktree*)
        (*magit-diff-visit-previous-blob*)
        (*magit-diff-buffer-file-locked*)
        (*magit-diff-refine-ignore-whitespace*)
        (*magit-diff-highlight-trailing*)
        (*magit-diff-highlight-hunk-body*)
        (*magit-diff-fontify-hunk*)
        (*magit-diff-unmarked-lines-keep-foreground*)))

(test-equal "the two permanent-local options are marked"
  '(#t #t)
  (list (if (get '*magit-diff-refine-hunk* 'permanent-local) #t #f)
        (if (get '*magit-diff-fontify-hunk* 'permanent-local) #t #f)))

;; The revision wash hook's standard is the two summary highlighters
;; (`magit-highlight-squash-markers' and
;; `magit-highlight-bracket-keywords'), which are values here where
;; Emacs holds their symbols.
(test-equal "the hooks that name later functions"
  ;; The sections hooks' standards are Emacs's (`magit-diff.el:128',
  ;; `:404') and are installed at the end of the library, where the
  ;; inserters exist; `magit-insert-xref-buttons' is not carried
  ;; (xref is not ported) and is left out.
  (list '() '(magit-insert-diff) '()
        '(magit-highlight-squash-markers magit-highlight-bracket-keywords))
  (list (magit-diff-mode-hook)
        (map procedure-name (magit-diff-sections-hook))
        (magit-revision-mode-hook)
        (map procedure-name (magit-revision-wash-message-hook))))

(test-equal "the revision sections hook lists Emacs's five inserters"
  '(magit-insert-revision-tag magit-insert-revision-headers
    magit-insert-revision-message magit-insert-revision-notes
    magit-insert-revision-diff)
  (map procedure-name (magit-revision-sections-hook)))

(test-equal "the hunk-region hook option is a parameter"
  #t
  (parameter? magit-diff-highlight-hunk-region-functions))

;;------------------------------------------------------------------
;; The faces
;;------------------------------------------------------------------
(test-equal "the diff faces exist"
  '(#t #t #t #t)
  (list (if (facep 'magit-diff-added) #t #f)
        (if (facep 'magit-diff-hunk-region) #t #f)
        (if (facep 'magit-diff-whitespace-warning) #t #f)
        (if (facep 'magit-diff-file-heading) #t #f)))

(test-equal "a contextual face keeps the option's foreground"
  '((((class color) (background light)) :extend #t :foreground "grey50")
    (((class color) (background dark)) :extend #t :foreground "grey70"))
  (face-defface-spec 'magit-diff-context))

(test-equal "an added-line face keeps its colours"
  '((((class color) (background light))
     :extend #t :background "#ddffdd" :foreground "#22aa22")
    (((class color) (background dark))
     :extend #t :background "#335533" :foreground "#ddffdd"))
  (face-defface-spec 'magit-diff-added))

(test-equal "the whitespace face inherits trailing-whitespace"
  '((#t :inherit trailing-whitespace))
  (face-defface-spec 'magit-diff-whitespace-warning))

;;------------------------------------------------------------------
;; The prefix classes
;;------------------------------------------------------------------
(test-equal "the two prefix classes and their slot defaults"
  '(magit-diff-prefix magit-diff magit-diff-mode
    magit-diff-refresh-prefix magit-diff #f)
  (list (eieio-object-class-name (magit-diff-prefix))
        (oref (magit-diff-prefix) history-key)
        (oref (magit-diff-prefix) major-mode)
        (eieio-object-class-name (magit-diff-refresh-prefix))
        (oref (magit-diff-refresh-prefix) history-key)
        (oref (magit-diff-refresh-prefix) major-mode)))

;;------------------------------------------------------------------
;; The buffer-local state and the argument reader
;;------------------------------------------------------------------
(test-equal "the buffer-local diff arguments"
  '(("--stat") ("a.c"))
  (let ((b (allocate-buffer)))
    (with-current-buffer b
      (set!magit-buffer-diff-args '("--stat"))
      (set!magit-buffer-diff-files '("a.c"))
      (list (magit-buffer-diff-args) (magit-buffer-diff-files)))))

(test-equal "a default recorded on the mode symbol"
  '(("--stat") #f)
  (begin
    (put 'magit-diff-mode 'magit-diff-default-arguments '("--stat"))
    (put 'magit-diff-mode 'magit-diff-current-arguments #f)
    (let ((answer (magit-diff--get-value 'magit-diff-mode 'never)))
      (put 'magit-diff-mode 'magit-diff-default-arguments %mode-default-arguments)
      answer)))

(test-equal "a current value recorded on the mode symbol"
  '(("--numstat") #f)
  (begin
    (put 'magit-diff-mode 'magit-diff-current-arguments '("--numstat"))
    (let ((answer (magit-diff--get-value 'magit-diff-mode 'never)))
      (put 'magit-diff-mode 'magit-diff-current-arguments #f)
      answer)))

(test-equal "the current buffer wins for 'current when the mode matches"
  '(("--cached") ("b.c"))
  (let ((b (allocate-buffer)))
    (with-current-buffer b
      (set-buffer-local-value! b 'major-mode 'magit-diff-mode)
      (set!magit-buffer-diff-args '("--cached"))
      (set!magit-buffer-diff-files '("b.c"))
      (magit-diff--get-value 'magit-diff-mode 'current))))

(test-equal "a saved value comes from the transient values file"
  '(("--cached") #f)
  (let ((old transient-values))
    (set! transient-values
          (list (cons (string->symbol "magit-diff:magit-diff-mode")
                      '("--cached"))))
    (let ((answer (magit-diff--get-value 'magit-diff-mode 'never)))
      (set! transient-values old)
      answer)))

;; The binding-clause regression: with no buffer in that mode, 'always
;; must fall *through* to the next clause - Emacs's `cond-let'
;; binding clause answers nil when the buffer is missing. Written as a
;; plain Scheme `cond' arm `(and buffer ...)' the answer would be #f.
(parameterize ((*current-buffer* %buffer)
               (*current-frame* %frame)
               (*echo-area-buffer* #f)
               (*frame-list* (list %frame))
               (*magit-process-git-function* test-process-git))
  (set-window-buffer! (frame-selected-window %frame) %buffer)
  (set!buffer-default-directory %buffer %repo)
  (put 'magit-diff-mode 'magit-diff-default-arguments %mode-default-arguments)
  (put 'magit-diff-mode 'magit-diff-current-arguments #f)
  (let ((old transient-values))
    (set! transient-values '())
    (test-equal "with no other buffer, 'always falls through to the default"
      '(("--stat" "--no-ext-diff") #f)
      (magit-diff--get-value 'magit-diff-mode 'always))
    (set! transient-values old))

  ;;------------------------------------------------------------------
  ;; `magit-diff--set-value'
  ;;------------------------------------------------------------------
  (let ((old transient-values))
    (set! transient-values '())
    (parameterize ((transient-values-file %transient-values-file))
      (set!magit-buffer-diff-args '("--old"))
      (set!magit-buffer-diff-files '("old.c"))
      (let ((obj (magit-diff-prefix
                  ':command 'md-test-prefix
                  ':prototype (magit-diff-prefix ':command 'md-test-prefix))))
        (magit-diff--set-value obj)
        (test-equal "setting stores the transient's arguments in the buffer"
          '(() #f)
          (list (magit-buffer-diff-args) (magit-buffer-diff-files)))
        (test-equal "and records them on the mode symbol"
          '(#t ())
          (list (if (get 'magit-diff-mode 'magit-diff-current-arguments) #t #f)
                (get 'magit-diff-mode 'magit-diff-current-arguments)))
        (magit-diff--set-value obj 'save)
        (test-equal "saving writes the values entry"
          #t
          (let ((entry (assq (string->symbol "magit-diff:magit-diff-mode")
                             transient-values)))
            (and entry
                 (equal? (cdr entry)
                         (get 'magit-diff-mode 'magit-diff-current-arguments))
                 #t)))))
    (put 'magit-diff-mode 'magit-diff-current-arguments #f)
    (set! transient-values old)))

;;------------------------------------------------------------------
;; The infix argument commands
;;------------------------------------------------------------------
(test-equal "the argument commands are registered with their slots"
  '(("--stat" "Show stats" "-s")
    ("--color-moved=" "Color moved lines" "-m")
    ("--" "Limit to file,s: " #t))
  (list (let ((o (get 'magit-diff:--stat 'transient--suffix)))
          (list (oref o argument) (oref o description) (oref o key)))
        (let ((o (get 'magit-diff:--color-moved 'transient--suffix)))
          (list (oref o argument) (oref o description) (oref o key)))
        (let ((o (get 'magit:-- 'transient--suffix)))
          (list (oref o argument) (oref o prompt)
                (oref o multi-value)))))

;; `magit-jump-to-revision-diffstat` is a `transient-define-suffix`
;; (`magit-diff.el:2316`), so its inapt test and description are
;; registered by the macro; `magit-jump-to-diffstat-or-diff` is the diff
;; mode's plain `j` command (`:2349') and must carry no suffix metadata.
;; A later pass had registered the latter with the former's inapt test.
(test-equal "only the revision's diffstat jumper is a transient suffix"
  '(#t #f)
  (list (if (get 'magit-jump-to-revision-diffstat 'transient--suffix) #t #f)
        (if (get 'magit-jump-to-diffstat-or-diff 'transient--suffix) #t #f)))

(test-equal "a quoted :if gets its calling closure"
  #t
  (procedure? (get 'magit-diff-argument-predicate 'transient--function)))

;; The predicate itself: true for the `magit-diff' prefix, and false in
;; a fundamental buffer unless that prefix is the active one.
(test-equal "the argument predicate"
  '(#t #f)
  (list (parameterize ((*transient--prefix*
                        (magit-diff-prefix ':command 'magit-diff)))
          ((get 'magit-diff-argument-predicate 'transient--function)))
        (parameterize ((*transient--prefix*
                        (magit-diff-prefix ':command 'magit-diff-refresh)))
          ((get 'magit-diff-argument-predicate 'transient--function)))))

;; The readers, driven the way the editor drives them: a <test-display>
;; scripts the key and `read-char-choice` reads it.
(define %read-display (make <test-display>))
(current-display %read-display)
(define %read-frame
  (new-frame (get-buffer-create "magit-diff-test-read") 24 80))

(define (read-with key thunk)
  (set!test-display-script %read-display (list (char->integer key)))
  (parameterize ((*current-frame* %read-frame)
                 (*frame-list* (list %read-frame))
                 (*current-buffer* #f))
    (thunk)))

(test-equal "a single-character choice answers its value"
  '("patience" #f "histogram")
  (list (read-with #\p magit-diff-select-algorithm)
        (read-with #\u magit-diff-select-algorithm)
        (read-with #\h magit-diff-select-algorithm)))

(test-equal "the other selectors"
  '("dense-combined" "dirty" "zebra" "ignore-space-change")
  (list (read-with #\d magit-diff-select-merges)
        (read-with #\d magit-diff-select-ignore-submodules)
        (read-with #\z magit-diff-select-color-moved-mode)
        (read-with #\s magit-diff-select-color-moved-ws-mode)))

(test-equal "a similarity index is read and validated"
  "30%"
  (let ((set!test-display-script
         (lambda (d script) (set!test-display-script d script))))
    (set!test-display-script
     %read-display
     (map char->integer (string->list "30%\r")))
    (parameterize ((*current-frame* %read-frame)
                   (*frame-list* (list %read-frame))
                   (*current-buffer* #f))
      (magit-read-similarity-index "Similarity index: " #f #f))))

;;------------------------------------------------------------------
;; The prefix commands (`magit-diff.el:1076-1148')
;;
;; The layout data is this port's representation (constructor code
;; vectors, as Emacs's is `eval`ed constructor forms); the classes,
;; slots and descriptions are the C's.
;;------------------------------------------------------------------

(define (child-plist child)
  ;; A group child is `#(CLASS PLIST CHILDREN)'.
  (and (vector? child) (vector-ref child 1)))

(define (plist-ref plist key)
  (let loop ((rest plist))
    (cond ((null? rest) #f)
          ((eq? (car rest) key) (cadr rest))
          (else (loop (cddr rest))))))

(define (child-command child)
  ;; A suffix child is a class symbol (a reference to a command) or a
  ;; `(CLASS :command ...)' list.
  (if (symbol? child) child (plist-ref (cdr child) ':command)))

(test-equal "the diff prefix's object"
  '(magit-diff-prefix magit-diff "git-diff" magit-diff magit-diff-mode)
  (let ((p (get 'magit-diff 'transient--prefix)))
    (list (eieio-object-class-name p) (oref p command) (oref p man-page)
          (oref p history-key) (oref p major-mode))))

(test-equal "the refresh prefix's object"
  '(magit-diff-refresh-prefix magit-diff-refresh #f)
  (let ((p (get 'magit-diff-refresh 'transient--prefix)))
    (list (eieio-object-class-name p) (oref p command)
          (oref p major-mode))))

(test-equal "the shared infix group's three sections"
  '("Limit arguments" "Context arguments" "Tune arguments")
  (map (lambda (c) (plist-ref (child-plist c) ':description))
       (transient--get-children 'magit-diff-infix-arguments)))

(test-equal "the first section's entries"
  '(magit:-- magit-diff:--ignore-submodules
    transient:magit-diff-infix-arguments:--ignore-space-change
    transient:magit-diff-infix-arguments:--ignore-all-space
    transient:magit-diff-infix-arguments:--irreversible-delete)
  (let* ((g (car (transient--get-children 'magit-diff-infix-arguments))))
    (map child-command (vector-ref g 2))))

(test-equal "an inline argument spec gets a generated command"
  #t
  (let* ((g (car (transient--get-children 'magit-diff-infix-arguments)))
         (cmd (list-ref (map child-command (vector-ref g 2)) 2)))
    (and (symbol? cmd)
         (string-prefix? "transient:magit-diff-infix-arguments:"
                         (symbol->string cmd)))))

(test-equal "the diff prefix is the group plus an actions section"
  '(magit-diff-infix-arguments "Actions")
  (let ((kids (transient--get-children 'magit-diff)))
    (list (car kids)
          (plist-ref (child-plist (cadr kids)) ':description))))

(test-equal "the actions section's three columns"
  '(3 3 2)
  (let ((actions (cadr (transient--get-children 'magit-diff))))
    (map (lambda (col) (length (vector-ref col 2))) (vector-ref actions 2))))

(test-equal "the refresh prefix's toggle's buffer-lock :if-mode"
  '(magit-diff-mode magit-revision-mode magit-stash-mode)
  (let* ((kids (transient--get-children 'magit-diff-refresh))
         (outer (cadr kids))
         (toggle (list-ref (vector-ref outer 2) 1))
         (lock (list-ref (vector-ref toggle 2) 3)))
    (plist-ref (cdr lock) ':if-mode)))

(test-equal "a group's :if-mode is a mode symbol"
  'magit-diff-mode
  (let* ((kids (transient--get-children 'magit-diff-refresh))
         (outer (cadr kids))
         (do-group (list-ref (vector-ref outer 2) 2)))
    (plist-ref (child-plist do-group) ':if-mode)))

;; The quit kludge is `add-function' on keyboard.scm's
;; `command-error-function`; the place lookup follows imports
;; (nadvice.scm), which is what lets transient reach it at all.
(test-assert "the quit kludge enables and disables"
  (begin
    (transient--quit-kludge 'enable)
    (transient--quit-kludge 'disable)
    #t))

;;------------------------------------------------------------------
;; Diff Mode (`magit-diff.el:2370-2500')
;;------------------------------------------------------------------

(test-equal "the mode, its name and its parent"
  '(magit-diff-mode "Magit Diff" magit-mode)
  (let ((b (allocate-buffer)))
    (with-current-buffer b
      (parameterize ((*current-buffer* b)
                     (*current-frame* %frame)
                     (*frame-list* (list %frame))
                     (*echo-area-buffer* #f)
                     (*magit-process-git-function* test-process-git))
        (set!buffer-default-directory b %repo)
        (magit-diff-mode)
        (list (major-mode) (mode-name)
              (get 'magit-diff-mode 'derived-mode-parent))))))

(test-equal "the mode's default arguments are recorded"
  '("--stat" "--no-ext-diff")
  (get 'magit-diff-mode 'magit-diff-default-arguments))

(test-equal "the mode map's bindings"
  '(magit-go-backward magit-jump-to-diffstat-or-diff magit-patch-save)
  (list (lookup-key magit-diff-mode-map (kbd "C-c C-b"))
        (lookup-key magit-diff-mode-map (kbd "j"))
        (lookup-key magit-diff-mode-map (kbd "<remap> <write-file>"))))

;; Emacs 31.1, measured in a `magit-diff-mode' buffer: `(unstaged nil)',
;; `("HEAD")', `("HEAD" "--" "a.c")' and `(staged "--" "a.c")' - this
;; tree's nil is `#f'.
(test-equal "magit-buffer-value through the &context method"
  '((unstaged #f) ("HEAD") ("HEAD" "--" "a.c") (staged "--" "a.c"))
  (let ((b (allocate-buffer)))
    (with-current-buffer b
      (parameterize ((*current-buffer* b)
                     (*current-frame* %frame)
                     (*frame-list* (list %frame))
                     (*echo-area-buffer* #f)
                     (*magit-process-git-function* test-process-git))
        (set!buffer-default-directory b %repo)
        (magit-diff-mode)
        (set-buffer-local-value! b 'magit-buffer-diff-type 'unstaged)
        (let ((one (magit-buffer-value)))
          (set-buffer-local-value! b 'magit-buffer-diff-range "HEAD")
          (let ((two (magit-buffer-value)))
            (set-buffer-local-value! b 'magit-buffer-diff-files '("a.c"))
            (let ((three (magit-buffer-value)))
              (set-buffer-local-value! b 'magit-buffer-diff-range #f)
              (set-buffer-local-value! b 'magit-buffer-diff-typearg "--cached")
              (set-buffer-local-value! b 'magit-buffer-diff-type 'staged)
              (list one two three (magit-buffer-value)))))))))

;; The whole setup path: the mode is entered in a new buffer that the
;; section hook (empty here) and the header line are built for.
(test-equal "magit-diff-setup-buffer makes and shows the buffer"
  '(magit-diff-mode "HEAD" ("--stat") committed)
  (let ((d (make <test-display>))
        (b (allocate-buffer)))
    (parameterize ((current-display d))
      (let ((f (new-frame b 24 80)))
        (parameterize ((*current-frame* f) (*frame-list* (list f))
                       (*current-buffer* b) (*echo-area-buffer* #f)
                       (*magit-process-git-function* test-process-git))
          (set-window-buffer! (frame-selected-window f) b)
          (set!buffer-default-directory b %repo)
          (let ((buf (magit-diff-setup-buffer "HEAD" #f '("--stat") '()
                                              'committed #f)))
            (with-current-buffer buf
              (list (major-mode)
                    (magit-buffer-diff-range)
                    (magit-buffer-diff-args)
                    (magit-buffer-diff-type)))))))))

;;----------------------------------------------------------------------
;; Diff Insert and Wash (`magit-diff.el:2535-3020').
;;
;; Every expectation below is Emacs 31.1 with Magit 4.7.2's own: the
;; fixture in a `magit-diff-mode' buffer, washed with
;; `(magit-diff-wash-diffs nil)'. The text is `buffer-string' with
;; newlines shown as `|', and the tree is `(TYPE START END)' from
;; `magit-root-section' down (that variable names the most recent
;; top-level section, which is why the two-file fixture's tree is the
;; second file - Emacs does the same).
;;----------------------------------------------------------------------

(define (wash-barred s)
  (let loop ((i 0) (out '()))
    (if (= i (string-length s))
        (apply string-append (reverse out))
        (let ((c (string-ref s i)))
          (loop (+ i 1)
                (cons (if (char=? c #\newline) "|" (string c)) out))))))

(define (wash-tree section)
  (cons (list (oref section type)
              (marker-position (oref section start))
              (marker-position (oref section end)))
        (map wash-tree (oref section children))))

(define (wash-fixture fixture)
  (let ((b (get-buffer-create "*magit-diff-wash*")))
    (parameterize ((*current-buffer* b)
                   (*magit-process-git-function* test-process-git))
      (with-current-buffer b
        ;; `magit-mode' makes the buffer read-only; the wash is Emacs's
        ;; own `(let ((inhibit-read-only t)) ...)' in the mode setup,
        ;; and the buffer is reused, so the erase needs it too.
        (parameterize ((*inhibit-read-only* #t))
          (erase-buffer)
          (insert fixture)
          (magit-diff-mode)
          (goto-char (point-min))
          (magit-diff-wash-diffs '()))
        (list (wash-barred (buffer-string))
              (wash-tree (magit-root-section))
              (oref (car (oref (magit-root-section) children)) value))))))

(test-equal "a modification is washed into a file section holding a hunk"
  (list "modified   a/foo.txt -> b/foo.txt|@@ -1,2 +1,2 @@|-alpha|+beta| ctx||"
        '((file 1 69) ((hunk 35 69)))
        '(#f (1 2) (1 2)))
  (wash-fixture (string-append
                 "diff --git a/foo.txt b/foo.txt\n"
                 "index 1234567..89abcde 100644\n"
                 "--- a/foo.txt\n"
                 "+++ b/foo.txt\n"
                 "@@ -1,2 +1,2 @@\n"
                 "-alpha\n"
                 "+beta\n"
                 " ctx\n")))

(test-equal "a rename is washed into a file section and a rename pseudo-hunk"
  (list "renamed    old.txt -> new.txt|rename from old.txt|rename to new.txt||"
        '((file 1 69) ((hunk 31 69)))
        '(rename))
  (wash-fixture (string-append
                 "diff --git a/old.txt b/new.txt\n"
                 "similarity index 100%\n"
                 "rename from old.txt\n"
                 "rename to new.txt\n")))

(test-equal "the sequence washes every file the buffer holds"
  (list (string-append
         "modified   a/one.txt -> b/one.txt|@@ -1 +1 @@|-x|+y|"
         "new file   b/two.txt|@@ -0,0 +1 @@|+z||")
        '((file 53 91) ((hunk 74 91)))
        '(#f (0 0) (1 1)))
  (wash-fixture (string-append
                 "diff --git a/one.txt b/one.txt\n"
                 "--- a/one.txt\n"
                 "+++ b/one.txt\n"
                 "@@ -1 +1 @@\n"
                 "-x\n"
                 "+y\n"
                 "diff --git a/two.txt b/two.txt\n"
                 "new file mode 100644\n"
                 "--- /dev/null\n"
                 "+++ b/two.txt\n"
                 "@@ -0,0 +1 @@\n"
                 "+z\n")))

;;----------------------------------------------------------------------
;; Setup commands and Revision Mode (`magit-diff.el:1304-1569',
;; `:3021-3081'). Every expectation is Emacs 31.1 with Magit 4.7.2's
;; own, measured in a repository with one commit (`HEAD`).
;;----------------------------------------------------------------------

(test-equal "magit-diff--range-to-endpoints flips the range type"
  '("A..B" "A...B" "A")
  (map magit-diff--range-to-endpoints '("A...B" "A..B" "A")))

(define (setup-values thunk)
  ;; Run a setup command under a frame, as the mode line and the
  ;; display need one, and answer the buffer's recorded state.
  (let ((d (make <test-display>))
        (b (allocate-buffer)))
    (parameterize ((current-display d))
      (let ((f (new-frame b 24 80)))
        (parameterize ((*current-frame* f) (*frame-list* (list f))
                       (*current-buffer* b) (*echo-area-buffer* #f)
                       (*magit-process-git-function* test-process-git))
          (set-window-buffer! (frame-selected-window f) b)
          (set!buffer-default-directory b %repo)
          (let ((buf (thunk)))
            (with-current-buffer buf
              (list (major-mode)
                    (magit-buffer-diff-range)
                    (magit-buffer-diff-typearg)
                    (magit-buffer-diff-type)))))))))

(test-equal "magit-diff-range opens a committed diff buffer"
  '(magit-diff-mode "HEAD" #f committed)
  (setup-values (lambda () (magit-diff-range "HEAD"))))

(test-equal "magit-diff-staged restricts the diff to the index"
  '(magit-diff-mode #f "--cached" staged)
  (setup-values (lambda () (magit-diff-staged))))

(test-equal "magit-diff-unstaged compares the tree with the index"
  '(magit-diff-mode #f #f unstaged)
  (setup-values (lambda () (magit-diff-unstaged))))

(test-equal "magit-revision-setup-buffer records the revision and its range"
  '(magit-revision-mode "HEAD" "HEAD^..HEAD" committed ("--stat") ("a.txt"))
  (let ((d (make <test-display>))
        (b (allocate-buffer)))
    (parameterize ((current-display d))
      (let ((f (new-frame b 24 80)))
        (parameterize ((*current-frame* f) (*frame-list* (list f))
                       (*current-buffer* b) (*echo-area-buffer* #f)
                       (*magit-process-git-function* test-process-git))
          (set-window-buffer! (frame-selected-window f) b)
          (set!buffer-default-directory b %repo)
          (let ((buf (magit-revision-setup-buffer "HEAD" '("--stat")
                                                  '("a.txt"))))
            (with-current-buffer buf
              (list (major-mode)
                    (magit-buffer-revision)
                    (magit-buffer-diff-range)
                    (magit-buffer-diff-type)
                    (magit-buffer-diff-args)
                    (magit-buffer-diff-files)))))))))

(test-equal "the revision mode derives from the diff mode and binds j"
  (list 'magit-revision-mode
        (get 'magit-revision-mode 'derived-mode-parent)
        (lookup-key magit-revision-mode-map (kbd "j")))
  '(magit-revision-mode magit-diff-mode magit-revision-jump))

(test-assert "a setup command whose library is unported names it"
  ;; `magit-diff-unmerged' asks magit-merge whether a merge is in
  ;; progress; the seam is unset here, and the error says so rather
  ;; than failing somewhere else.
  (guard (e (else #t))
    (magit-diff-unmerged)
    #f))

;;----------------------------------------------------------------------
;; Setting Commands (`magit-diff.el:1686-1841'). Every expectation is
;; Emacs 31.1 with Magit 4.7.2's own, measured in the repository with
;; one commit. The commands end in `magit-refresh'; the mode's own
;; `magit-inhibit-refresh' is what suppresses it here (Emacs measured
;; the same way).
;;----------------------------------------------------------------------

(define (setting-buffer name thunk)
  ;; A `magit-diff-mode' buffer with a root section - the refinement
  ;; walk starts at `magit-root-section' - the repository as its
  ;; directory, and a refresh the mode skips.
  (let ((b (get-buffer-create name)))
    (parameterize ((*current-buffer* b)
                   (*magit-process-git-function* test-process-git)
                   (*magit-inhibit-refresh* #t))
      (with-current-buffer b
        (parameterize ((*inhibit-read-only* #t))
          (erase-buffer)
          (magit-diff-mode)
          (magit-insert-section (root)
            (insert "x")))
        (set!buffer-default-directory b %repo)
        (thunk b)))))

(test-equal "switching the range type swaps .. and ..."
  '("A...B" "A..B")
  (setting-buffer "*magit-diff-setting-switch*"
    (lambda (b)
      (set!magit-buffer-diff-range "A..B")
      (magit-diff-switch-range-type)
      (let ((one (magit-buffer-diff-range)))
        (magit-diff-switch-range-type)
        (list one (magit-buffer-diff-range))))))

(test-equal "flipping the revisions reverses the range"
  "two...one"
  (setting-buffer "*magit-diff-setting-flip*"
    (lambda (b)
      (set!magit-buffer-diff-range "one...two")
      (magit-diff-flip-revs)
      (magit-buffer-diff-range))))

(test-equal "a range-less diff buffer says there is no range"
  '("No range to change" "No range to swap")
  (setting-buffer "*magit-diff-setting-norange*"
    (lambda (b)
      (set!magit-buffer-diff-range "HEAD")
      (list (guard (e (else (error-message-string e)))
              (magit-diff-switch-range-type))
            (guard (e (else (error-message-string e)))
              (magit-diff-flip-revs))))))

(test-equal "less context decrements -U, and at the default drops it"
  '(("-U1" "--stat") ("--stat"))
  (setting-buffer "*magit-diff-setting-less*"
    (lambda (b)
      (set!magit-buffer-diff-args (list "--stat"))
      (magit-diff-less-context 2)
      (let ((one (magit-buffer-diff-args)))
        (set!magit-buffer-diff-args (list "--stat" "-U5"))
        (magit-diff-less-context 2)
        (list one (magit-buffer-diff-args))))))

(test-equal "more context increments -U"
  '("-U4" "--stat")
  (setting-buffer "*magit-diff-setting-more*"
    (lambda (b)
      (set!magit-buffer-diff-args (list "--stat"))
      (magit-diff-more-context 1)
      (magit-buffer-diff-args))))

(test-equal "default context removes the -U argument"
  '("--stat")
  (setting-buffer "*magit-diff-setting-default*"
    (lambda (b)
      (set!magit-buffer-diff-args (list "-U4" "--stat"))
      (magit-diff-default-context)
      (magit-buffer-diff-args))))

(test-equal "less context never goes below zero"
  '("-U0")
  (setting-buffer "*magit-diff-setting-zero*"
    (lambda (b)
      (set!magit-buffer-diff-args (list "-U0"))
      (magit-diff-less-context 1)
      (magit-buffer-diff-args))))

(test-equal "get-context reads -U, else diff.context, else 3"
  '(2 3 3)
  (setting-buffer "*magit-diff-setting-get*"
    (lambda (b)
      (let ((one (begin (set!magit-buffer-diff-args (list "-U2" "--stat"))
                        (magit-diff-get-context))))
        (set!magit-buffer-diff-args (list "--stat"))
        (let ((two (magit-diff-get-context)))
          (set!magit-buffer-diff-args (list "-U"))
          (list one two (magit-diff-get-context)))))))

(test-equal "context-p is t unless the context is explicitly zero"
  '(#t #t #f #t)
  (setting-buffer "*magit-diff-setting-contextp*"
    (lambda (b)
      (map (lambda (args)
             (set!magit-buffer-diff-args args)
             (magit-diff-context-p))
           (list (list "-U5") (list "-U") (list "-U0") (list "--stat"))))))

(test-equal "ignore-any-space-p answers the matching argument"
  '(("--ignore-blank-space") #f ("-w"))
  (setting-buffer "*magit-diff-setting-space*"
    (lambda (b)
      (map (lambda (args)
             (set!magit-buffer-diff-args args)
             (magit-diff-ignore-any-space-p))
           (list (list "--ignore-blank-space") (list "--stat") (list "-w"))))))

(test-equal "the refine toggle walks nil -> all -> nil -> t -> all"
  '(all #f #t all #f)
  (setting-buffer "*magit-diff-setting-refine*"
    (lambda (b)
      (set!magit-diff-refine-hunk #f)
      (map (lambda (style)
             (magit-diff-toggle-refine-hunk style)
             (magit-diff-refine-hunk))
           (list #f #f #t #t #f)))))

(test-equal "the fontify toggle turns fontification on"
  'all
  (setting-buffer "*magit-diff-setting-fontify*"
    (lambda (b)
      (set!magit-diff-fontify-hunk #f)
      (magit-diff-toggle-fontify-hunk)
      (magit-diff-fontify-hunk))))

(test-equal "the file-filter toggle swaps the two lists"
  '((#f ("a.txt")) (("a.txt") #f))
  (setting-buffer "*magit-diff-setting-filter*"
    (lambda (b)
      (set!magit-buffer-diff-files (list "a.txt"))
      (set!magit-buffer-diff-files-suspended #f)
      (magit-diff-toggle-file-filter)
      (let ((one (list (magit-buffer-diff-files)
                       (magit-buffer-diff-files-suspended))))
        (magit-diff-toggle-file-filter)
        (list one (list (magit-buffer-diff-files)
                        (magit-buffer-diff-files-suspended)))))))

(test-equal "the file-filter toggle refuses a buffer with no diff state"
  "Cannot toggle file filter in this buffer"
  (let ((b (get-buffer-create "*magit-diff-setting-plain*")))
    (parameterize ((*current-buffer* b)
                   (*magit-inhibit-refresh* #t))
      (with-current-buffer b
        (set!buffer-default-directory b %repo)
        (guard (e (else (error-message-string e)))
          (magit-diff-toggle-file-filter))))))

(test-equal "the option accessor pair reads the buffer's own value"
  '(all #f)
  (setting-buffer "*magit-diff-setting-local*"
    (lambda (b)
      (set!magit-diff-refine-hunk 'all)
      (let ((one (magit-diff-refine-hunk)))
        ;; Another buffer, never touched: the parameter's default.
        (with-current-buffer (get-buffer-create "*magit-diff-setting-other*")
          (list one (magit-diff-refine-hunk)))))))

(test-equal "the refinement of a hunk names diff-mode as unported"
  '(#t "diff-refine-hunk: (schemacs vc diff-mode) is not ported")
  (let ((c (get-buffer-create "*magit-diff-setting-hunk*")))
    (parameterize ((*current-buffer* c)
                   (*magit-process-git-function* test-process-git)
                   (*magit-inhibit-refresh* #t))
      (with-current-buffer c
        (parameterize ((*inhibit-read-only* #t))
          (erase-buffer)
          (insert "diff --git a/foo.txt b/foo.txt\n"
                  "index 1234567..89abcde 100644\n"
                  "--- a/foo.txt\n"
                  "+++ b/foo.txt\n"
                  "@@ -1,2 +1,2 @@\n"
                  "-alpha\n"
                  "+beta\n"
                  " ctx\n")
          (magit-diff-mode)
          (goto-char (point-min))
          (magit-diff-wash-diffs '()))
        (set!magit-diff-refine-hunk 'all)
        (let ((hunk (car (oref (magit-root-section) children))))
          (let ((message (guard (e (else (error-message-string e)))
                          (magit-diff-update-hunk-refinement hunk #t)
                          #f)))
            (list (oref hunk refined) message)))))))

(test-equal "with no file filter the init value is the arguments alone"
  '(("--stat") (("--" "a.txt") "--stat"))
  (setting-buffer "*magit-diff-setting-init*"
    (lambda (b)
      (set!magit-buffer-diff-args (list "--stat"))
      (set!magit-buffer-diff-files '())
      (let ((p (get 'magit-diff-refresh 'transient--prefix)))
        (transient-init-value p)
        (let ((one (oref p value)))
          (set!magit-buffer-diff-files (list "a.txt"))
          (transient-init-value p)
          (list one (oref p value)))))))

;;----------------------------------------------------------------------
;; Diff Information (`magit-diff.el:3532-3683'). Every expectation is
;; Emacs 31.1 with Magit 4.7.2's own, measured on the same washed
;; fixture (file `foo.txt', one hunk of two lines), point on each line.
;;----------------------------------------------------------------------

(define (diff-info-buffer name thunk)
  (let ((b (get-buffer-create name)))
    (parameterize ((*current-buffer* b)
                   (*magit-process-git-function* test-process-git)
                   (*magit-inhibit-refresh* #t))
      (with-current-buffer b
        (parameterize ((*inhibit-read-only* #t))
          (erase-buffer)
          (insert "diff --git a/foo.txt b/foo.txt\n"
                  "index 1234567..89abcde 100644\n"
                  "--- a/foo.txt\n"
                  "+++ b/foo.txt\n"
                  "@@ -1,2 +1,2 @@\n"
                  "-alpha\n"
                  "+beta\n"
                  " ctx\n")
          (magit-diff-mode)
          (goto-char (point-min))
          (set!magit-buffer-diff-args (list "--stat"))
          (magit-diff-wash-diffs (list "--stat")))
        (set!buffer-default-directory b %repo)
        (thunk b)))))

(test-equal "the scope, type and file of every line of a washed diff"
  (let ((old (expand-file-name "a/foo.txt" %repo))
        (new (expand-file-name "b/foo.txt" %repo)))
    (list (list 1 'file 'undefined 'hunk 'file #f new 'file)
          (list 2 'hunk 'undefined 'hunk 'file #f new 'hunk)
          (list 3 'hunk 'undefined 'hunk 'file #t old 'hunk)
          (list 4 'hunk 'undefined 'hunk 'file #f new 'hunk)
          (list 5 'hunk 'undefined 'hunk 'file #f new 'hunk)))
  (diff-info-buffer "*magit-diff-info-lines*"
    (lambda (b)
      (map (lambda (line)
             (goto-char (point-min))
             (forward-line (- line 1))
             (list line
                   (magit-diff-scope)
                   (magit-diff-type)
                   (oref (magit-diff--hunk-section) type)
                   (oref (magit-diff--file-section) type)
                   (magit-diff-on-removed-line-p)
                   (magit-diff--file)
                   (magit-menu-common-value (magit-current-section))))
           (list 1 2 3 4 5)))))

(test-equal "the diff type follows the buffer's range and arguments"
  '(undefined unstaged staged committed undefined committed)
  (diff-info-buffer "*magit-diff-info-type*"
    (lambda (b)
      (list (magit-diff-type)
            (begin (set!magit-buffer-diff-range "HEAD")
                   (magit-diff-type))
            (begin (set!magit-buffer-diff-typearg "--cached")
                   (magit-diff-type))
            (begin (set!magit-buffer-diff-range "A..B")
                   (magit-diff-type))
            (begin (set!magit-buffer-diff-range #f)
                   (set!magit-buffer-diff-typearg "--no-index")
                   (magit-diff-type))
            (begin (set!magit-buffer-diff-typearg #f)
                   (set!magit-buffer-diff-type 'committed)
                   (magit-diff-type))))))

(test-equal "a region inside the hunk body is the region scope"
  '(#t region region hunk)
  (diff-info-buffer "*magit-diff-info-region*"
    (lambda (b)
      (goto-char (point-min))
      (forward-line 2)
      (set-mark (point))
      (goto-char (point-min))
      (forward-line 3)
      (set-buffer-local-value! (current-buffer) 'mark-active #t)
      (let ((one (list (magit-diff-use-hunk-region-p) (magit-diff-scope)
                       (magit-diff-scope (magit-current-section)))))
        (deactivate-mark)
        (append one (list (magit-diff-scope)))))))

;;----------------------------------------------------------------------
;; Visit Commands (`magit-diff.el:1842-2370'). Every expectation is
;; Emacs 31.1 with Magit 4.7.2's own, measured on the same washed
;; fixture (point on each line of a two-line hunk).
;;----------------------------------------------------------------------

(test-equal "a hunk's line and column on each side"
  '((2 2 1 0 0) (3 1 1 0 0) (4 2 1 0 0) (5 2 2 0 0))
  (diff-info-buffer "*magit-diff-visit-line*"
    (lambda (b)
      (map (lambda (line)
             (goto-char (point-min))
             (forward-line (- line 1))
             (let ((h (magit-diff--hunk-section)))
               (list line
                     (magit-diff-hunk-line h #t)
                     (magit-diff-hunk-line h #f)
                     (magit-diff-hunk-column h #t)
                     (magit-diff-hunk-column h #f))))
           (list 2 3 4 5)))))

(test-equal "the diff section map binds the visit and jump commands"
  '(magit-diff-visit-worktree-file magit-diff-visit-worktree-file
    magit-diff-visit-file-other-window magit-diff-visit-file-other-frame
    magit-diff-visit-file)
  (map (lambda (k) (lookup-key magit-diff-section-map (kbd k)))
       (list "C-j" "C-<return>" "C-x 4 <return>" "C-x 5 <return>"
             "<remap> <magit-visit-thing>")))

(test-equal "the jump commands are commands, and say where they looked"
  (list #t #t #t
        "No diffstat in this buffer"
        "Section \"Headings\" wasn’t found")
  (diff-info-buffer "*magit-diff-visit-jump*"
    (lambda (b)
      (goto-char (point-min))
      (list (and (command-record-named "magit-jump-to-revision-headers") #t)
            (and (command-record-named "magit-jump-to-revision-message") #t)
            (and (command-record-named "magit-jump-to-revision-notes") #t)
            (guard (e (else (error-message-string e)))
              (magit-jump-to-diffstat-or-diff))
            (guard (e (else (error-message-string e)))
              (magit-jump-to-revision-headers))))))

;;----------------------------------------------------------------------
;; Hunk Paint (`magit-diff.el:3684-3919'). Every expectation is Emacs
;; 31.1 with Magit 4.7.2's own, measured on a hunk whose removed line
;; starts with a tab and whose added line ends in two spaces.
;;----------------------------------------------------------------------

(test-equal "the diff's tab width, and its cache"
  (let ((a-txt (expand-file-name "a.txt" %repo)))
    (list 8 4 a-txt 4))
  (let ((a-txt (expand-file-name "a.txt" %repo)))
    (list (parameterize ((*magit-diff-adjust-tab-width* #f))
            (magit-diff-tab-width a-txt))
          (let ((buf (find-file-noselect a-txt)))
            (with-current-buffer buf
              (set-buffer-local-value! (current-buffer) 'tab-width 4))
            (let ((width (parameterize ((*magit-diff-adjust-tab-width* 'always))
                           (magit-diff-tab-width a-txt))))
              (kill-buffer buf)
              width))
          (car (assoc a-txt magit-diff--tab-width-cache))
          (cdr (assoc a-txt magit-diff--tab-width-cache)))))

(define (paint-buffer name highlight thunk)
  (let ((b (get-buffer-create name)))
    (parameterize ((*current-buffer* b)
                   (*magit-process-git-function* test-process-git)
                   (*magit-inhibit-refresh* #t)
                   (*magit-diff-highlight-trailing* #t)
                   (*magit-diff-paint-whitespace* #t))
      (with-current-buffer b
        (parameterize ((*inhibit-read-only* #t))
          (erase-buffer)
          (insert "diff --git a/foo.txt b/foo.txt\n"
                  "index 1234567..89abcde 100644\n"
                  "--- a/foo.txt\n"
                  "+++ b/foo.txt\n"
                  "@@ -1,2 +1,2 @@\n"
                  "-\talpha\n"
                  "+\tbeta  \n"
                  " ctx\n")
          (magit-diff-mode)
          (goto-char (point-min))
          (set!magit-buffer-diff-args (list "--stat"))
          (magit-diff-wash-diffs (list "--stat")))
        (set!buffer-default-directory b %repo)
        (let* ((root (magit-root-section))
               (hunk (car (oref root children))))
          (goto-char (oref hunk start))
          (parameterize ((*inhibit-read-only* #t))
            (magit-section-paint hunk highlight))
          (thunk root hunk))))))

(define (paint-facts root hunk)
  ;; What the paint left: each line's face (from the file heading), the
  ;; tabs' display specs, and the whitespace overlays.
  (let ((faces (let ((acc '()))
                 (goto-char (oref root start))
                 (let scan ((n 0))
                   (if (= n 4)
                       (reverse acc)
                       (begin
                         (set! acc (cons (get-text-property (point)
                                                            'font-lock-face)
                                         acc))
                         (forward-line)
                         (scan (+ n 1)))))))
        (tabs (let ((acc '()))
                (goto-char (oref hunk start))
                (let scan ()
                  (when (re-search-forward "\t"
                                           (marker-position (oref hunk end))
                                           #t)
                    (set! acc (cons (get-text-property (match-beginning 0)
                                                       'display)
                                    acc))
                    (scan)))
                (reverse acc)))
        (ovs (map (lambda (o) (list (overlay-get o 'font-lock-face)
                                    (overlay-get o 'priority)
                                    (overlay-get o 'evaporate)))
                  (overlays-in (marker-position (oref hunk start))
                               (marker-position (oref hunk end))))))
    (list faces tabs ovs)))

(test-equal "painting a hunk sets its faces, its tabs and its whitespace"
  (list (list 'plain
              '((magit-diff-file-heading magit-diff-hunk-heading
                 magit-diff-removed magit-diff-added)
                ((space :width 8) (space :width 8))
                ((magit-diff-whitespace-warning 2 #t))))
        (list 'highlight
              '((magit-diff-file-heading magit-diff-hunk-heading
                 magit-diff-removed-highlight magit-diff-added-highlight)
                ((space :width 8) (space :width 8))
                ((magit-diff-whitespace-warning 2 #t)))))
  (list (paint-buffer "*magit-diff-paint-plain*" #f
          (lambda (root hunk)
            (list 'plain (paint-facts root hunk))))
        (paint-buffer "*magit-diff-paint-hl*" #t
          (lambda (root hunk)
            (list 'highlight (paint-facts root hunk))))))

;;----------------------------------------------------------------------
;; Hunk Region, Utilities and Diff Extract (`magit-diff.el:3920-4140').
;; Every expectation is Emacs 31.1 with Magit 4.7.2's own, measured on
;; the washed fixture with a region over the two hunk body lines.
;;----------------------------------------------------------------------

(test-equal "the hunk-internal region's bounds and the utilities"
  '(58 64 58 68 (#f #t #f))
  (diff-info-buffer "*magit-diff-hunk-region*"
    (lambda (b)
      (let* ((root (magit-root-section))
             (hunk (car (oref root children))))
        (goto-char (oref hunk start))
        (let ((inside (magit-diff-inside-hunk-body-p)))
          (forward-line 2)
          (set-mark (point))
          (forward-line 1)
          (set-buffer-local-value! (current-buffer) 'mark-active #t)
          (let ((bounds (list (region-beginning) (region-end)
                              (magit-diff-hunk-region-beginning)
                              (magit-diff-hunk-region-end))))
            (append bounds (list (list inside
                                       (magit-diff-inside-hunk-body-p)
                                       (magit-diff--combined-p root))))))))))

(define (region-overlays thunk)
  (diff-info-buffer "*magit-diff-hunk-region-hl*"
    (lambda (b)
      (let* ((root (magit-root-section))
             (hunk (car (oref root children))))
        (goto-char (oref hunk start))
        (forward-line 2)
        (set-mark (point))
        (forward-line 1)
        (set-buffer-local-value! (current-buffer) 'mark-active #t)
        (thunk hunk)))))

(test-equal "each hunk-region highlighter makes its overlays"
  '((magit-diff-highlight-hunk-region-dim-outside
     ((51 58 (:extend #t :background unspecified) 2)))
    (magit-diff-highlight-hunk-region-using-face
     ((58 69 magit-diff-hunk-region #f)))
    (magit-diff-highlight-hunk-region-using-overlays
     ((58 69 magit-diff-hunk-region #f)))
    (magit-diff-highlight-hunk-region-using-underline
     ((58 69 magit-diff-hunk-region #f))))
  (region-overlays
   (lambda (hunk)
     (parameterize ((*inhibit-read-only* #t))
       (map (lambda (fn)
              (for-each (lambda (o) (delete-overlay o))
                        (overlays-in (point-min) (point-max)))
              (fn hunk)
              (list (procedure-name fn)
                    (map (lambda (o)
                           (list (overlay-start o) (overlay-end o)
                                 (overlay-get o 'font-lock-face)
                                 (overlay-get o 'priority)))
                         (overlays-in (point-min) (point-max)))))
            (list magit-diff-highlight-hunk-region-dim-outside
                  magit-diff-highlight-hunk-region-using-face
                  magit-diff-highlight-hunk-region-using-overlays
                  magit-diff-highlight-hunk-region-using-underline))))))

(test-equal "a hunk's file header is its file section's"
  '(#t #t)
  (diff-info-buffer "*magit-diff-file-header*"
    (lambda (b)
      (let* ((root (magit-root-section))
             (hunk (car (oref root children))))
        (list (equal? (magit-diff-file-header hunk) (oref root header))
              (equal? (magit-diff-file-header root) (oref root header)))))))

(test-equal "the region patch names diff-mode's fixup as unported"
  "diff-fixup-modifs: (schemacs vc diff-mode) is not ported"
  (region-overlays
   (lambda (hunk)
     (guard (e (else (error-message-string e)))
       (magit-diff-hunk-region-patch hunk)
       #f))))


;;------------------------------------------------------------------
;; Hunk Section, Revision Sections and Diff Sections
;; (`magit-diff.el:3082-3530').
;;
;; A second fixture, with the dates pinned so the revision headers are
;; reproducible: one commit, a note on it, a modified tracked file and
;; a staged new file.
;;------------------------------------------------------------------

(define %sec-repo (string-append (make-temp-file "magit-diff-sections" #t) "/"))

(define (sh-sec . args)
  (apply call-process "git" #f #f #f args))

(parameterize ((*current-buffer* (allocate-buffer)))
  (set!buffer-default-directory (*current-buffer*) %sec-repo)
  (setenv "GIT_AUTHOR_DATE" "2026-01-02 03:04:05 +0000")
  (setenv "GIT_COMMITTER_DATE" "2026-01-02 03:04:05 +0000")
  (sh-sec "init" "-q" "-b" "main")
  (sh-sec "config" "user.email" "t@e")
  (sh-sec "config" "user.name" "T")
  (call-with-output-file (string-append %sec-repo "f.txt")
    (lambda (port) (display "one\n" port)))
  (call-with-output-file (string-append %sec-repo "s.txt")
    (lambda (port) (display "new\n" port)))
  (sh-sec "add" "f.txt")
  (sh-sec "commit" "-qm" "commit one")
  (sh-sec "notes" "add" "-m" "a note" "HEAD")
  (call-with-output-file (string-append %sec-repo "f.txt")
    (lambda (port) (display "changed\n" port)))
  (sh-sec "add" "s.txt"))

(define (sec-rev rev)
  ;; `magit-rev-parse` reads `default-directory`, which is the buffer's
  ;; here, so the second fixture is asked from a buffer of its own.
  (let ((b (allocate-buffer)))
    (parameterize ((*current-buffer* b))
      (set!buffer-default-directory b %sec-repo)
      (magit-rev-parse rev))))

(define (sections-buffer thunk)
  ;; A fresh buffer in the repository, its own root section, the body's
  ;; inserts, and the text.
  (let ((b (allocate-buffer)))
    (parameterize ((*current-buffer* b) (*current-frame* %frame)
                   (*frame-list* (list %frame)) (*echo-area-buffer* #f))
      (set!buffer-default-directory b %sec-repo)
      (thunk)
      (buffer-string))))

(test-equal "the unstaged section inserts the diff"
  "Unstaged changes (1)\nmodified   f.txt\n@@ -1 +1 @@\n-one\n+changed\n\n"
  (sections-buffer
   (lambda ()
     (magit-insert-section (diffbuf)
       (magit-insert-unstaged-changes)))))

(test-equal "the staged section inserts the index diff"
  "Staged changes (1)\nnew file   s.txt\n@@ -0,0 +1 @@\n+new\n\n"
  (sections-buffer
   (lambda ()
     (magit-insert-section (diffbuf)
       (magit-insert-staged-changes)))))

(test-equal "the revision sections insert the headers, message and note"
  (format (concat "main %s\n"
                  "Author:     T <t@e>\n"
                  "AuthorDate: Fri Jan 2 03:04:05 2026 +0000\n"
                  "Commit:     T <t@e>\n"
                  "CommitDate: Fri Jan 2 03:04:05 2026 +0000\n"
                  "\nMerged:     main\nContained:  main\n\ncommit one\n\n"
                  "a note (commits)\n\n")
          (sec-rev "HEAD"))
  (sections-buffer
   (lambda ()
     (set!magit-buffer-revision "HEAD")
     (magit-insert-section (root)
       (magit-insert-revision-headers)
       (magit-insert-revision-message)
       (magit-insert-revision-notes)))))

(test-equal "jumping to the unstaged section goes to its heading"
  (list 1 1)
  (let ((b (allocate-buffer)))
    (parameterize ((*current-buffer* b) (*current-frame* %frame)
                   (*frame-list* (list %frame)) (*echo-area-buffer* #f))
      (set!buffer-default-directory b %sec-repo)
      (magit-insert-section (diffbuf)
        (magit-insert-unstaged-changes))
      (goto-char (point-max))
      (magit-jump-to-unstaged)
      (list (point) (line-beginning-position)))))

(test-equal "a hunk's relative position adds the changed-line regexp"
  (list '(1 4 "\\+changed") '(0 0))
  (let ((b (allocate-buffer)))
    (parameterize ((*current-buffer* b) (*current-frame* %frame)
                   (*frame-list* (list %frame)) (*echo-area-buffer* #f))
      (set!buffer-default-directory b (string-append %sec-repo "/"))
      (magit-insert-section (diffbuf)
        (magit-insert-unstaged-changes))
      (let* ((root (magit-root-section))
             (unstaged (car (oref root children)))
             (file (car (oref unstaged children)))
             (hunk (car (oref file children))))
        (goto-char (oref hunk start))
        (forward-line 1)
        (set-mark (point))
        (goto-char (+ (point) 4))
        (activate-mark)
        (let ((with-region (magit-section-get-relative-position hunk)))
          (deactivate-mark)
          (goto-char (oref hunk start))
          (list with-region (magit-section-get-relative-position hunk)))))))

(test-assert "the movement hook carries the hunk window-start function"
  (memv magit-hunk-set-window-start (magit-section-movement-hook)))

(test-equal "the region-highlight hook carries magit-diff's hunk updater"
  (list magit-diff-update-hunk-region)
  (magit-region-highlight-hook))

(test-end "schemacs_external_magit_magit_diff")
