;; Tests for `(schemacs external magit magit-log)' tranche 1: the
;; options and faces, the buffer-local log state, the transient prefix
;; classes and their methods, and the argument machinery.
;;
;; Every expectation was measured on Emacs 31.1 with Magit 4.7.2 first.
;; The git-calling paths use the same `call-process' stand-in as
;; `magit-git-test.scm', against a real temporary repository - the
;; 'always clause of `magit-log--get-value' asks
;; `magit-get-mode-buffer', which asks for the repository's toplevel.
;;--------------------------------------------------------------
(import
 (scheme base)
 (only (guile) call-with-output-file)
 (only (srfi 64) test-assert test-equal test-begin test-end)
 (only (schemacs buffer)
       allocate-buffer *current-buffer* current-buffer set!buffer-default-directory
       set-buffer-local-value! with-current-buffer get-buffer-create)
 (only (schemacs files) kill-buffer)
 (only (schemacs frame)
       new-frame *current-frame* *frame-list* *echo-area-buffer*
       frame-selected-window set-window-buffer!)
 (only (schemacs callproc) call-process)
 (only (schemacs files) make-temp-file)
 (only (schemacs intervals) get put)
 (only (schemacs faces) facep face-defface-spec)
 (only (schemacs custom) custom-variable-p)
 (only (schemacs core eieio) oref oset eieio-object-class-name)
 (only (schemacs external magit magit-git)
       *magit-process-git-function* magit--git-executable
       magit-process-git-arguments)
 (only (schemacs external magit magit-log)
       ;; options
       *magit-log-remove-graph-args* *magit-log-revision-headers-format*
       *magit-log-auto-more* *magit-log-margin*
       *magit-log-margin-show-committer-date*
       *magit-log-show-refname-after-summary* magit-log-wash-summary-hook
       *magit-log-trailer-labels* *magit-log-color-graph-limit*
       *magit-log-show-signatures-limit* *magit-log-buffer-file-locked*
       *magit-log-select-show-usage* magit-log-select-margin
       *magit-log-section-commit-count* *magit-log-merged-commit-count*
       ;; classes and methods
       magit-log-prefix magit-log-refresh-prefix
       ;; buffer-local state and the argument machinery
       magit-buffer-log-revisions set!magit-buffer-log-revisions
       magit-buffer-log-args set!magit-buffer-log-args
       magit-buffer-log-files set!magit-buffer-log-files
       magit-log-arguments magit-log--get-value magit-log--set-value
       ;; the prefixes and arguments
       magit-log magit-log-refresh magit-log-infix-arguments
       magit-log-infix-arguments--show-p
       magit-read-file-trace magit-log-read-revs-map
       ;; Log Mode
       magit-log-mode magit-log-mode-map magit-log-setup-buffer
       magit-log-goto-commit-section magit-log-goto-same-commit
       magit-log--color-graph magit-log--maybe-drop-color-graph
       magit-log-header-line-arguments magit-log-header-line-sentence
       *magit-log-header-line-function*
       ;; the setup/limit/mode/shortlog/movement commands
       magit-log-current magit-log-head magit-log-related magit-log-other
       magit-log-branches magit-log-matching-branches magit-log-matching-tags
       magit-log-all-branches magit-log-all magit-log-reflog
       magit-log-buffer-file magit-log-trace-definition
       magit-diff-trace-definition magit-log-merged
       magit-delete-shelved-branch magit-log-toggle-commit-limit
       magit-log-double-commit-limit magit-log-half-commit-limit
       magit-log-set-commit-limit magit-log-get-commit-limit
       magit-log-bury-buffer magit-log-move-to-parent
       magit-log-move-to-revision magit-shortlog magit-git-shortlog
       magit-shortlog-since magit-shortlog-range
       magit-reference-movement-faces magit-previous-reference
       magit-next-reference
       ;; Log Margin
       magit-log-margin-show-shortstat set!magit-log-margin-show-shortstat
       magit-log-margin-width magit-toggle-log-margin-style
       magit-log-format-margin magit-log-format-author-margin
       magit-log-format-shortstat-margin
       ;; the wash
       magit--insert-log magit-log-heading-re magit-log-heading-format
       magit-log-wash-log magit-log-wash-rev magit-log--wash-summary
       magit-log-refresh-buffer magit-commit-section-map
       magit-module-commit-section-map
       ;; movement hooks, select and cherry modes
       magit-log-maybe-show-more-commits
       magit-log-maybe-update-revision-buffer
       magit-log-maybe-update-blob-buffer magit-log-select-mode
       magit-log-select-mode-map magit-log-select magit-log-select-pick
       magit-log-select-quit magit-log-select-setup-buffer
       magit-buffer-log-revisions set!magit-buffer-log-revisions
       magit-cherry-mode magit-cherry-mode-map magit-buffer-cherry-range
       set!magit-buffer-cherry-range magit-cherry-setup-buffer
       magit-insert-cherry-headers magit-insert-cherry-commits
       ;; log sections
       magit-cherry-sections-hook magit-log-section-map
       magit-jump-to-unpulled-from-upstream
       magit-jump-to-unpulled-from-pushremote
       magit-jump-to-unpushed-to-upstream
       magit-jump-to-unpushed-to-pushremote magit-status-sections-hook
       magit-insert-unpulled-from-upstream
       magit-insert-unpushed-to-upstream-or-recent
       magit-insert-recent-commits magit-log-insert-child-count)
 (only (schemacs keymap) lookup-key)
 (only (schemacs transient) transient-values transient--get-children
       transient--suffix-prototype)
 (only (schemacs subr) error-message-string string-prefix-p)
 (only (schemacs command) command-record-named)
 (only (schemacs external magit magit-git)
       *magit-process-git-function* magit--git-executable
       magit-process-git-arguments)
 (only (schemacs intervals) plist-member)
 (only (schemacs buffer) mode-name *inhibit-read-only* erase-buffer)
 (only (schemacs editfns) buffer-string)
 (only (schemacs search) string-match-p)
 (only (schemacs external magit magit-base) magit-unpulled-section
       magit-unpushed-section)
 (only (schemacs external magit magit-section) magit-root-section
       magit-section-movement-hook magit-mouse-set-point-hook
       magit-section-ident-value)
 (only (schemacs external magit magit-diff) magit-diff-dwim)
 (only (schemacs external magit magit-mode) magit-buffer-value))

(define %repo (string-append (make-temp-file "magit-log-test" #t) "/"))

(define (sh . args)
  (apply call-process "git" #f #f #f args))

(parameterize ((*current-buffer* (allocate-buffer)))
  (set!buffer-default-directory (*current-buffer*) %repo)
  (sh "init" "-q")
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

;; `magit-log-mode` records its default arguments at load; the test
;; that temporarily replaces the property puts this back.
(define %mode-default-arguments
  (get 'magit-log-mode 'magit-log-default-arguments))

(define %buffer (allocate-buffer))
(define %frame (new-frame %buffer 24 80))

(test-begin "schemacs_external_magit_magit_log")

;;------------------------------------------------------------------
;; The options
;;------------------------------------------------------------------
(test-equal "the log options' defaults"
  '(("--follow" "-G" "-S" "-L") #f #f 256 256 #t both 10 20)
  (list (*magit-log-remove-graph-args*)
        (*magit-log-auto-more*)
        (*magit-log-margin-show-committer-date*)
        (*magit-log-color-graph-limit*)
        (*magit-log-show-signatures-limit*)
        (*magit-log-buffer-file-locked*)
        (*magit-log-select-show-usage*)
        (*magit-log-section-commit-count*)
        (*magit-log-merged-commit-count*)))

(test-equal "the margin options keep their five-element form"
  '(#t age magit-log-margin-width #t 18)
  (*magit-log-margin*))

(test-equal "the select margin is derived from the log margin"
  (*magit-log-margin*)
  (magit-log-select-margin))

(test-equal "the revision headers format starts with the body separator"
  "%+b%+N\nAuthor:    %aN <%aE>\nCommitter: %cN <%cE>"
  (*magit-log-revision-headers-format*))

(test-equal "the wash hook's standard is the two summary highlighters"
  '("magit-highlight-squash-markers" "magit-highlight-bracket-keywords")
  (map (lambda (f) (symbol->string (procedure-name f)))
       (magit-log-wash-summary-hook)))

(test-assert "the wash hook is a customizable variable"
  (custom-variable-p 'magit-log-wash-summary-hook))

(test-assert "the trailer labels option is a customizable variable"
  (custom-variable-p '*magit-log-trailer-labels*))

(test-equal "the two obsolete variables carry their replacement"
  (list 'magit-log-wash-summary-hook #f "Magit 4.3.0")
  (get 'magit-log-highlight-keywords 'byte-obsolete-variable))

;;------------------------------------------------------------------
;; The faces
;;------------------------------------------------------------------
(test-equal "the log faces exist"
  '(#t #t #t #t)
  (list (if (facep 'magit-log-graph) #t #f)
        (if (facep 'magit-log-author) #t #f)
        (if (facep 'magit-log-date) #t #f)
        (if (facep 'magit-header-line-log-select) #t #f)))

(test-equal "the graph face keeps its two background arms"
  '((((class color) (background light)) :foreground "grey30")
    (((class color) (background  dark)) :foreground "grey80"))
  (face-defface-spec 'magit-log-graph))

;;------------------------------------------------------------------
;; The prefix classes
;;------------------------------------------------------------------
(test-equal "the two prefix classes and their slot defaults"
  '(magit-log-prefix magit-log magit-log-mode
    magit-log-refresh-prefix magit-log #f)
  (list (eieio-object-class-name (magit-log-prefix))
        (oref (magit-log-prefix) history-key)
        (oref (magit-log-prefix) major-mode)
        (eieio-object-class-name (magit-log-refresh-prefix))
        (oref (magit-log-refresh-prefix) history-key)
        (oref (magit-log-refresh-prefix) major-mode)))

;;------------------------------------------------------------------
;; The buffer-local state and the argument reader
;;------------------------------------------------------------------
(test-equal "the buffer-local log state"
  '(("HEAD") ("--all") ("a.txt"))
  (let ((b (allocate-buffer)))
    (with-current-buffer b
      (set!magit-buffer-log-revisions '("HEAD"))
      (set!magit-buffer-log-args '("--all"))
      (set!magit-buffer-log-files '("a.txt"))
      (list (magit-buffer-log-revisions) (magit-buffer-log-args)
            (magit-buffer-log-files)))))

(test-equal "a default recorded on the mode symbol"
  '(("--stat") #f)
  (begin
    (put 'magit-log-mode 'magit-log-default-arguments '("--stat"))
    (let ((answer (magit-log--get-value 'magit-log-mode 'never)))
      (put 'magit-log-mode 'magit-log-default-arguments %mode-default-arguments)
      answer)))

(test-equal "a current value recorded on the mode symbol"
  '(("--numstat") #f)
  (begin
    (put 'magit-log-mode 'magit-log-current-arguments '("--numstat"))
    (let ((answer (magit-log--get-value 'magit-log-mode 'never)))
      (put 'magit-log-mode 'magit-log-current-arguments #f)
      answer)))

(test-equal "the current buffer wins for 'current when the mode matches"
  '(("--cached") ("b.c"))
  (let ((b (allocate-buffer)))
    (with-current-buffer b
      (set-buffer-local-value! b 'major-mode 'magit-log-mode)
      (set!magit-buffer-log-args '("--cached"))
      (set!magit-buffer-log-files '("b.c"))
      (magit-log--get-value 'magit-log-mode 'current))))

(test-equal "a saved value comes from the transient values file"
  '(("--cached") #f)
  (let ((old transient-values))
    (set! transient-values
          (list (cons (string->symbol "magit-log:magit-log-mode")
                      '("--cached"))))
    (let ((answer (magit-log--get-value 'magit-log-mode 'never)))
      (set! transient-values old)
      answer)))

(test-equal "a mode with nothing recorded answers nil for both"
  '(#f #f)
  (magit-log--get-value 'nothing-here-mode 'never))

;; The binding clause: with no buffer in that mode, 'always must fall
;; *through* to the recorded value - and with one, its state must be
;; read. Emacs's `cond-let' binding clause answers nil when the buffer
;; is missing; a plain Scheme `cond' arm `(and buffer ...)' would not
;; fall through.
(parameterize ((*current-buffer* %buffer)
               (*current-frame* %frame)
               (*echo-area-buffer* #f)
               (*frame-list* (list %frame))
               (*magit-process-git-function* test-process-git))
  (set-window-buffer! (frame-selected-window %frame) %buffer)
  (set!buffer-default-directory %buffer %repo)
  (let ((old transient-values))
    (set! transient-values '())
    (test-equal "with no other buffer, 'always falls through to the default"
      '(#f #f)
      (magit-log--get-value 'some-log-mode 'always))
    ;; A buffer is a match when its mode is right *and* its
    ;; `magit--default-directory' equals the repository's toplevel -
    ;; Emacs's own test. A plain buffer has that slot unset and is not
    ;; a match.
    (test-equal "with a buffer of the mode, 'always reads its state"
      '(("--stat") ("f.txt"))
      (let ((b (get-buffer-create "*mlog-other*")))
        (with-current-buffer b
          (set!buffer-default-directory b %repo)
          (set-buffer-local-value! b 'magit--default-directory %repo)
          (set-buffer-local-value! b 'major-mode 'some-log-mode)
          (set!magit-buffer-log-args '("--stat"))
          (set!magit-buffer-log-files '("f.txt")))
        (let ((answer (magit-log--get-value 'some-log-mode 'always)))
          (kill-buffer b)
          answer)))
    (test-equal "a buffer of another repository is not a match"
      '(#f #f)
      (let ((b (get-buffer-create "*mlog-elsewhere*")))
        (with-current-buffer b
          (set!buffer-default-directory b %repo)
          (set-buffer-local-value! b 'magit--default-directory "/tmp/")
          (set-buffer-local-value! b 'major-mode 'some-log-mode)
          (set!magit-buffer-log-args '("--stat")))
        (let ((answer (magit-log--get-value 'some-log-mode 'always)))
          (kill-buffer b)
          answer)))
    (set! transient-values old)))

;; The 'direct conversion lands on `magit-direct-use-buffer-arguments'
;; ('selected), whose first clause matches when the current buffer's
;; major mode is the mode asked about - no git needed.
(test-equal "magit-log-arguments answers the buffer's value outside a prefix"
  '(("--all") ())
  (let ((b (allocate-buffer)))
    (with-current-buffer b
      (set-buffer-local-value! b 'major-mode 'some-log-mode)
      (set!magit-buffer-log-args '("--all"))
      (magit-log-arguments 'some-log-mode))))

;;------------------------------------------------------------------
;; The prefixes, the infix group and the argument commands
;; (`magit-log.el:468-672')
;;------------------------------------------------------------------

;; The same two readers the magit-diff suite uses: a layout child is
;; `#(CLASS PLIST CHILDREN)' and its plist is a flat `(:key value ...)'
;; list.
(define (child-plist child) (vector-ref child 1))
(define (child-command child) (plist-ref (cdr child) ':command))
(define (plist-ref plist key)
  (let loop ((rest plist))
    (cond ((not (pair? rest)) #f)
          ((eq? (car rest) key) (and (pair? (cdr rest)) (cadr rest)))
          (else (loop (cddr rest))))))

(test-equal "the shared infix group's four sections"
  '("Commit limiting" "History simplification" "Commit ordering" "Formatting")
  (map (lambda (c) (plist-ref (child-plist c) ':description))
       (transient--get-children 'magit-log-infix-arguments)))

(test-equal "each section is gated on the shared predicate"
  '(magit-log-infix-arguments--show-p magit-log-infix-arguments--show-p
    magit-log-infix-arguments--show-p magit-log-infix-arguments--show-p)
  (map (lambda (c) (plist-ref (child-plist c) ':if))
       (transient--get-children 'magit-log-infix-arguments)))

;; Emacs's `:if' a bare function name is its symbol, resolved through
;; the obarray at menu setup; here the parser attaches the calling
;; closure to the symbol (`%register-predicate-definition!'), which is
;; what a *group's* predicate needs - a group bypasses the suffix
;; parser.
(test-assert "the group predicate's symbol has its calling closure"
  (procedure? (get 'magit-log-infix-arguments--show-p 'transient--function)))

(test-equal "the first section's entries"
  '(magit-log:-n magit:--author magit-log:--since magit-log:--until
    magit-log:--grep
    transient:magit-log-infix-arguments:--regexp-ignore-case
    transient:magit-log-infix-arguments:--invert-grep
    magit-log:-G magit-log:-S magit-log:-L
    transient:magit-log-infix-arguments:--merges
    transient:magit-log-infix-arguments:--no-merges
    transient:magit-log-infix-arguments:--first-parent)
  (let ((g (car (transient--get-children 'magit-log-infix-arguments))))
    (map child-command (vector-ref g 2))))

(test-equal "the log prefix is the infix group plus five sections"
  '(magit-log-infix-arguments "Log" "" "Reflog" "Wiplog" "Other")
  (let ((kids (transient--get-children 'magit-log)))
    (cons (car kids)
          (map (lambda (c) (plist-ref (child-plist c) ':description))
               (vector-ref (cadr kids) 2)))))

(test-equal "the log section's keys and commands"
  '(("l" magit-log-current) ("o" magit-log-other)
    ("h" magit-log-head) ("u" magit-log-related))
  (let* ((kids (transient--get-children 'magit-log))
         (g (car (vector-ref (cadr kids) 2))))
    (map (lambda (c) (list (plist-ref (cdr c) ':key)
                           (child-command c)))
         (vector-ref g 2))))

(test-equal "the Wiplog section is gated on magit-wip-mode"
  'magit-wip-mode
  (let* ((kids (transient--get-children 'magit-log))
         (g (list-ref (vector-ref (cadr kids) 2) 3)))
    (plist-ref (child-plist g) ':if-non-nil)))

(test-equal "the refresh prefix's argument section is gated on the mode"
  '(magit-log-mode magit-log-mode)
  (let* ((kids (transient--get-children 'magit-log-refresh)))
    (list (plist-ref (child-plist (cadr kids)) ':if-not-mode)
          (plist-ref (child-plist
                      (list-ref (vector-ref (list-ref kids 2) 2) 2))
                     ':if-mode))))

(test-equal "the prefix classes and their slots"
  '((magit-log-prefix magit-log magit-log-mode)
    (magit-log-refresh-prefix magit-log #f))
  (map (lambda (name)
         (let ((p (get name 'transient--prefix)))
           (list (eieio-object-class-name p) (oref p history-key)
                 (oref p major-mode))))
       '(magit-log magit-log-refresh)))

(test-equal "the number option's prototype"
  '(transient-option "-n" "-n")
  (let ((p (transient--suffix-prototype 'magit-log:-n)))
    (list (eieio-object-class-name p) (oref p argument) (oref p shortarg))))

(test-equal "the ordering option is a switch set"
  '(transient-switches ("topo" "author-date" "date"))
  (let ((p (transient--suffix-prototype 'magit-log:--*-order)))
    (list (eieio-object-class-name p) (oref p choices))))

(test-equal "the author option takes multiple values"
  '(repeat "--author=")
  (let ((p (transient--suffix-prototype 'magit:--author)))
    (list (oref p multi-value) (oref p argument))))

(test-equal "the read-revs map keeps SPC self-inserting"
  'self-insert-command
  (let ((b (lookup-key magit-log-read-revs-map "SPC")))
    (and (procedure? b) (procedure-name b))))

;; Loading magit-log alone leaves the trace reader's seam unset (the
;; magit-files library installs it, and `magit-all' loads everything);
;; the error names what to load.
(test-equal "the trace reader names its missing library"
  "magit-read-file-from-rev: load `(schemacs external magit magit-all)' first"
  (guard (e (else (error-message-string e)))
    (magit-read-file-trace)
    #f))

;;------------------------------------------------------------------
;; Log Mode (`magit-log.el:1124-1330')
;;------------------------------------------------------------------

(test-equal "the log mode's name and parent"
  '("Magit Log" magit-mode)
  (let ((b (allocate-buffer)))
    (with-current-buffer b
      (magit-log-mode)
      (list (mode-name) (get 'magit-log-mode 'derived-mode-parent)))))

(test-equal "the mode's default arguments are recorded at load"
  '("--graph" "-n256" "--decorate")
  (get 'magit-log-mode 'magit-log-default-arguments))

(test-equal "the mode map's limit keys"
  '(magit-log-toggle-commit-limit magit-log-double-commit-limit
    magit-log-half-commit-limit magit-log-bury-buffer)
  (map (lambda (key) (lookup-key magit-log-mode-map key))
       '("=" "+" "-" "q")))

(test-equal "the header-line sentence names the revs and files"
  '("Commits in HEAD"
    "Commits in a..b in reverse touching f.txt")
  (list (magit-log-header-line-sentence '("HEAD")
                                        '("--graph" "-n256" "--decorate") #f)
        (magit-log-header-line-sentence '("a..b") '("--reverse") '("f.txt"))))

(test-equal "the header-line argument form is the command line"
  '("git log --graph HEAD --" "git log --")
  (list (magit-log-header-line-arguments '("HEAD") '("--graph") #f)
        (magit-log-header-line-arguments #f #f #f)))

(test-equal "the option's standard is the sentence function now"
  'magit-log-header-line-sentence
  (procedure-name (*magit-log-header-line-function*)))

;; Emacs's nil for the emptied argument list is '() here (`remove'
;; answers a list).
(test-equal "the color graph is dropped without --graph or for a too large limit"
  '((("--color" "--graph") #t)
    (() #f)
    (("--graph") #f))
  (let ((b (allocate-buffer)))
    (with-current-buffer b
      (list (list (magit-log--maybe-drop-color-graph '("--color" "--graph") 10)
                  (magit-log--color-graph))
            (list (magit-log--maybe-drop-color-graph '("--color") 10)
                  (magit-log--color-graph))
            (list (magit-log--maybe-drop-color-graph '("--graph") 10)
                  (magit-log--color-graph))))))

(test-equal "the buffer's value is its revisions, then its files"
  '(("HEAD" "--" "f.txt") ("HEAD"))
  (let ((b (allocate-buffer)))
    (with-current-buffer b
      (magit-log-mode)
      (set!magit-buffer-log-revisions '("HEAD"))
      (set!magit-buffer-log-files '("f.txt"))
      (let ((both (magit-buffer-value)))
        (set!magit-buffer-log-files #f)
        (list both (magit-buffer-value))))))

;;------------------------------------------------------------------
;; The setup, limit, mode, shortlog and movement commands
;; (`magit-log.el:696-1113')
;;------------------------------------------------------------------

(test-equal "the built-in command list keeps its keys"
  '(magit-log-current magit-log-head magit-log-related magit-log-other
    magit-log-branches magit-log-matching-branches magit-log-matching-tags
    magit-log-all-branches magit-log-all magit-log-reflog
    magit-log-buffer-file magit-log-trace-definition
    magit-diff-trace-definition magit-log-merged
    magit-delete-shelved-branch)
  (map (lambda (name) (and (command-record-named (symbol->string name)) name))
       '(magit-log-current magit-log-head magit-log-related magit-log-other
         magit-log-branches magit-log-matching-branches magit-log-matching-tags
         magit-log-all-branches magit-log-all magit-log-reflog
         magit-log-buffer-file magit-log-trace-definition
         magit-diff-trace-definition magit-log-merged
         magit-delete-shelved-branch)))

;; `magit-log-set-commit-limit' ends by refreshing, and this tree's
;; `magit-log-refresh-buffer' arrives with the Log Sections tranche;
;; the guard keeps the state the command set.
(define (run-limit fn)
  (let ((b (allocate-buffer)))
    (with-current-buffer b
      (magit-log-mode)
      (guard (e (else #f))
        (fn))
      (magit-buffer-log-args))))

(test-equal "the commit limit arithmetic"
  '(3 ("-n6" "--graph") ("-n3" "--graph") ("--graph")
    #f ("-n256" "--graph"))
  (let ((b (allocate-buffer)))
    (with-current-buffer b
      (magit-log-mode)
      (set!magit-buffer-log-args '("-n3" "--graph"))
      (let ((limit (magit-log-get-commit-limit))
            (double (begin (guard (e (else #f))
                            (magit-log-set-commit-limit *))
                           (magit-buffer-log-args)))
            (half (begin (guard (e (else #f))
                           (magit-log-set-commit-limit /))
                         (magit-buffer-log-args)))
            (toggle (begin (guard (e (else #f))
                              (magit-log-set-commit-limit (lambda (_n _d) #f)))
                           (magit-buffer-log-args))))
        (set!magit-buffer-log-args '("--graph"))
        (let ((none (magit-log-get-commit-limit))
              (double-none (begin (guard (e (else #f))
                                    (magit-log-set-commit-limit *))
                                  (magit-buffer-log-args))))
          (list limit double half toggle none double-none))))))

(test-equal "the shortlog prefix's two sections"
  '("Arguments" "Shortlog")
  (map (lambda (c) (plist-ref (child-plist c) ':description))
       (transient--get-children 'magit-shortlog)))

(test-equal "the reference movement watches twelve faces"
  12
  (length magit-reference-movement-faces))

;;------------------------------------------------------------------
;; Log Margin (`magit-log.el:1688-1772')
;;------------------------------------------------------------------

(test-equal "the margin width the styles produce"
  '(30 23)
  (list (magit-log-margin-width 'age #t 18)
        (magit-log-margin-width 'age-abbreviated #t 18)))

(test-equal "the shortstat toggle is buffer-local and changes the width"
  '(#f 30 #t 16 #f 30)
  (let ((b (allocate-buffer)))
    (with-current-buffer b
      (magit-log-mode)
      (let ((before (list (magit-log-margin-show-shortstat)
                          (magit-log-margin-width 'age #t 18))))
        (set!magit-log-margin-show-shortstat
         (not (magit-log-margin-show-shortstat)))
        (let ((after (list (magit-log-margin-show-shortstat)
                           (magit-log-margin-width 'age #t 18))))
          (set!magit-log-margin-show-shortstat
           (not (magit-log-margin-show-shortstat)))
          (append before after
                  (list (magit-log-margin-show-shortstat)
                        (magit-log-margin-width 'age #t 18))))))))

;;------------------------------------------------------------------
;; The wash (`magit-log.el:1245-1697')
;;------------------------------------------------------------------

(test-equal "the heading regexp starts with the graph group"
  #t
  (string-prefix-p "^\\(?4:" magit-log-heading-re))

(test-assert "the heading format asks git for a form feed between fields"
  (and (string-prefix? "--format=" magit-log-heading-format)
       (string-contains magit-log-heading-format "%x0c")))

;; The end-to-end wash: git's own output through `magit--insert-log',
;; as Emacs 31.1 with Magit 4.7.2 produced "83ae7b0 * master c" for the
;; equivalent fixture. The commit's hash and branch name are whatever
;; this repository's are, so the assertion is the shape and the section
;; tree, not the literal line.
(parameterize ((*current-buffer* %buffer)
               (*current-frame* %frame)
               (*echo-area-buffer* #f)
               (*frame-list* (list %frame))
               (*magit-process-git-function* test-process-git))
  (set-window-buffer! (frame-selected-window %frame) %buffer)
  (set!buffer-default-directory %buffer %repo)
  (test-equal "washing git log's output builds a commit section"
    '((commit) #t)
    (let ((b (allocate-buffer)))
      (with-current-buffer b
        (set!buffer-default-directory b %repo)
        (magit-log-mode)
        (set-buffer-local-value! b 'magit--right-margin-config
                                 (list #t 'age 18 #f 0))
        (parameterize ((*inhibit-read-only* #t))
          (erase-buffer)
          (magit--insert-log #t '("HEAD") '("--graph" "-n256" "--decorate") #f))
        (let ((root (magit-root-section)))
          (list (list (oref root type))
                (let ((text (buffer-string)))
                  (and (string-match-p "^[0-9a-f]+ \\* .* c\n$" text)
                       #t))))))))

;;------------------------------------------------------------------
;; The movement hooks, Select Mode and Cherry Mode
;; (`magit-log.el:1699-1956')
;;------------------------------------------------------------------

(test-equal "the movement hooks are registered on both hook lists"
  '(#t #t #t)
  (list (and (memq magit-log-maybe-show-more-commits
                   (magit-section-movement-hook)) #t)
        (and (memq magit-log-maybe-update-revision-buffer
                   (magit-section-movement-hook)) #t)
        (and (memq magit-log-maybe-show-more-commits
                   (magit-mouse-set-point-hook)) #t)))

(test-equal "the select mode's name, parent and default arguments"
  '("Magit Select" magit-log-mode ("--graph" "-n256" "--decorate"))
  (let ((b (allocate-buffer)))
    (with-current-buffer b
      (magit-log-select-mode)
      (list (mode-name) (get 'magit-log-select-mode 'derived-mode-parent)
            (get 'magit-log-select-mode 'magit-log-default-arguments)))))

(test-equal "the select mode's pick and quit keys"
  '(magit-log-select-pick magit-log-select-pick magit-log-select-quit)
  (map (lambda (key) (lookup-key magit-log-select-mode-map key))
       '("." "e" "q")))

(test-equal "the cherry mode's name, parent and keys"
  '("Magit Cherry" magit-mode magit-log-bury-buffer magit-margin-settings)
  (let ((b (allocate-buffer)))
    (with-current-buffer b
      (magit-cherry-mode)
      (list (mode-name) (get 'magit-cherry-mode 'derived-mode-parent)
            (lookup-key magit-cherry-mode-map "q")
            (lookup-key magit-cherry-mode-map "L")))))

(test-equal "the buffer value of a select buffer is its revisions"
  '("HEAD" "master")
  (let ((b (allocate-buffer)))
    (with-current-buffer b
      (magit-log-select-mode)
      (set!magit-buffer-log-revisions '("HEAD" "master"))
      (magit-buffer-value))))

(test-equal "the buffer value of a cherry buffer is its range"
  "up..head"
  (let ((b (allocate-buffer)))
    (with-current-buffer b
      (magit-cherry-mode)
      (set!magit-buffer-cherry-range "up..head")
      (magit-buffer-value))))

;;------------------------------------------------------------------
;; The Log Sections (`magit-log.el:1958-2156')
;;------------------------------------------------------------------

(test-equal "the cherry section hook's real standard is installed"
  '(magit-insert-cherry-headers magit-insert-cherry-commits)
  (map procedure-name (magit-cherry-sections-hook)))

(test-equal "the section map remaps visit-thing to the diff command"
  'magit-diff-dwim
  (lookup-key magit-log-section-map (vector 'remap 'magit-visit-thing)))

;; Emacs answers these three for a section whose value is the string.
(test-equal "the section identity values"
  '("..@{upstream}" "@{upstream}.." "..@{push}")
  (list (magit-section-ident-value
         (let ((s (magit-unpulled-section)))
           (oset s value "..@{upstream}") s))
        (magit-section-ident-value
         (let ((s (magit-unpushed-section)))
           (oset s value "@{upstream}..") s))
        (magit-section-ident-value
         (let ((s (magit-unpulled-section)))
           (oset s value "..x") s))))

(test-equal "the four jumpers are commands"
  '(#t #t #t #t)
  (map (lambda (name) (and (command-record-named (symbol->string name)) #t))
       '(magit-jump-to-unpulled-from-upstream
         magit-jump-to-unpulled-from-pushremote
         magit-jump-to-unpushed-to-upstream
         magit-jump-to-unpushed-to-pushremote)))

(test-equal "the recent-commits inserter exists and the count is the option"
  '(#t 10 ())
  (list (procedure? magit-insert-recent-commits)
        (*magit-log-section-commit-count*)
        (magit-status-sections-hook)))

(test-end)
