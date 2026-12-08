;;; magit-transient.scm --- Support for transients  -*- scheme -*-
;;
;; A port of GNU Magit's `lisp/magit-transient.el'
;; (<https://github.com/magit/magit>), in the file's order: the
;; Magit-specific transient classes and their methods.
;;
;; Representation notes (the tree's usual ones):
;;
;;   * `defcustom' -> `define-custom', read by calling it
;;     (`(transient-prefer-reading-value)').
;;   * `transient--prefix' is the parameter `*transient--prefix*'; its
;;     value is the prefix object or #f.
;;   * A string's elements are code points, `%length' counts characters
;;     and a `when' in value position is not Emacs's nil.
;;   * `##' forms are `(llama ... % ...)', llama.el's readable name.
;;--------------------------------------------------------------

(define-library (schemacs external magit magit-transient)
  (import
    (scheme base)
    (rename (schemacs external cond-let cond-let)
            (cond-let--and$ and$)
            (cond-let--thread$ thread$)
            (cond-let--when$ when$)
            (cond-let--and-let* and-let*)
            (cond-let--and-let and-let)
            (cond-let--if-let* if-let*)
            (cond-let--if-let if-let)
            (cond-let--when-let* when-let*)
            (cond-let--when-let when-let)
            (cond-let--while-let* while-let*)
            (cond-let--while-let while-let))
    (only (schemacs external cond-let cond-let) cond-let cond-let*)
    (schemacs external llama llama)
    (only (schemacs core eieio)
          defclass cl-defmethod oref oset slot-boundp)
    (only (schemacs core cl-macs) cl-typep)
    (only (schemacs core pcase) pcase pcase-let*)
    (only (schemacs core cl-seq) cl-set-difference)
    (only (schemacs core subr-x) string-join)
    (only (schemacs transient)
          transient-variable <transient-variable>
          transient-init-scope transient-init-value
          transient-infix-read transient-infix-set
          transient-format-description transient-format-value
          transient-prefer-reading-value
          *transient--prefix*
          transient--with-emergency-exit transient--with-suspended-override)
    (only (schemacs external magit magit-base)
          magit-completing-read magit-completing-read-multiple
          magit--delete-text-properties)
    (only (schemacs external magit magit-git)
          magit-get magit-get-all magit-get-boolean magit-set magit-set-all
          magit-git-lines magit-list-refnames magit-get-current-branch
          magit-branch-or-commit-at-point)
    (only (schemacs external magit magit-mode) magit-refresh)
    (only (schemacs external magit magit-process)
          magit-process-git magit-call-git)
    (only (schemacs command) prefix-numeric-value current-prefix-arg)
    (only (schemacs editfns)
          message format buffer-substring point-min point-max save-excursion
          propertize)
    (only (schemacs fns) concat mapcar mapconcat)
    (only (schemacs search) string-match match-end regexp-quote)
    (only (schemacs subr) split-string string-prefix-p with-temp-buffer)
    (only (schemacs fileio) expand-file-name))

  (export
    magit--git-variable <magit--git-variable>
    magit--git-variable:choices <magit--git-variable:choices>
    magit--git-variable:boolean <magit--git-variable:boolean>
    magit--git-variable:urls <magit--git-variable:urls>
    magit--git-variable-get magit--git-variable-list-choices
    magit-transient-read-person magit-transient-read-persons
    magit-list-people magit-transient-read-revision)

  (begin

    ;;----------------------------------------------------------------
    ;; Classes - `:36'
    ;;----------------------------------------------------------------

    (defclass magit--git-variable (transient-variable)
      ((scope       :initarg :scope)
       (global      :initarg :global      :initform #f)
       (default     :initarg :default     :initform #f)
       (location                          :initform #f)
       (accessible-format                 :initform "%i%k %d is %v")))

    (defclass magit--git-variable:choices (magit--git-variable)
      ((choices     :initarg :choices)
       (fallback    :initarg :fallback    :initform #f)))

    (defclass magit--git-variable:boolean (magit--git-variable:choices)
      ((choices     :initarg :choices     :initform '("true" "false"))))

    (defclass magit--git-variable:urls (magit--git-variable)
      ((seturl-arg  :initarg :seturl-arg  :initform #f)))

    ;;----------------------------------------------------------------
    ;; Init - `:58'
    ;;----------------------------------------------------------------

    (cl-defmethod transient-init-scope ((obj magit--git-variable))
      (oset obj scope
            (cond ((*transient--prefix*)
                   (oref (*transient--prefix*) scope))
                  ((slot-boundp obj 'scope)
                   ((oref obj scope) obj))
                  (else #f))))

    (cl-defmethod transient-init-value ((obj magit--git-variable))
      (oset obj variable (format (oref obj variable) (oref obj scope)))
      (cond-let
        ((oref obj global)
         (oset obj location 'global)
         (oset obj value (magit--git-variable-get obj "--global")))
        ((magit-get-boolean "extensions.worktreeConfig")
         (let ((val (magit--git-variable-get obj "--worktree")))
           (oset obj location 'worktree)
           (oset obj value val)))
        (#t
         (oset obj location 'local)
         (oset obj value (magit--git-variable-get obj "--local")))))

    (define (magit--git-variable-get obj arg)
      (let ((var (oref obj variable)))
        (cond
         ((cl-typep obj 'magit--git-variable:boolean)
          (with-temp-buffer
            (and (= 0 (magit-process-git #t "config" "--bool" arg var))
                 (buffer-substring (point-min) (- (point-max) 1)))))
         ((oref obj multi-value)
          (magit-get-all arg var))
         (else
          (magit-get arg var)))))

    ;;----------------------------------------------------------------
    ;; Read - `:95'
    ;;----------------------------------------------------------------

    (cl-defmethod transient-infix-read :around ((obj magit--git-variable:urls))
      (transient--with-emergency-exit
        (transient--with-suspended-override
         (mapcar (lambda (url)
                   (if (string-prefix-p "~" url)
                       (expand-file-name url)
                       url))
                 (cl-call-next-method obj)))))

    (cl-defmethod transient-infix-read :around ((obj magit--git-variable))
      (pcase (list (and (= (prefix-numeric-value (current-prefix-arg)) 16)
                        (magit-get-boolean "extensions.worktreeConfig"))
                   (oref obj location))
        ('(#t local)
         (oset obj location 'worktree)
         (oref obj value))
        ('(#t worktree)
         (oset obj location 'local)
         (magit-set #f "--worktree" (oref obj variable))
         (magit--git-variable-get obj "--local"))
        (_ (cl-call-next-method obj))))

    (cl-defmethod transient-infix-read ((obj magit--git-variable:choices))
      (let ((choices (oref obj choices)))
        (when (procedure? choices)
          (set! choices (choices)))
        (cond-let
          ((or (transient-prefer-reading-value) (current-prefix-arg))
           (let* ((pair (magit--git-variable-list-choices obj))
                  (choices (cdr pair))
                  (unset (or (car pair) "(unset)"))
                  (choice
                   (magit-completing-read
                    (format "Set `%s' to" (oref obj variable))
                    (append (mapcar magit--delete-text-properties choices)
                            (list (propertize unset 'face
                                              'transient-inactive-value)))
                    #f #t)))
             (if (equal? choice unset) #f choice)))
          ((oref obj value)
           (let ((value (oref obj value)))
             (cadr (member value choices))))
          (#t
           (car choices)))))

    ;;----------------------------------------------------------------
    ;; Readers - `:157'
    ;;----------------------------------------------------------------

    (define (magit-transient-read-person prompt initial-input history)
      (magit-completing-read
       prompt (magit-list-people) #f #f initial-input history))

    (define (magit-transient-read-persons prompt initial-input history)
      (magit-completing-read-multiple
       prompt (magit-list-people) #f #f initial-input history))

    (define (magit-list-people)
      (mapcar (llama save-excursion
                (and (string-match "\\`[ \t]+[0-9]+\t" %)
                     (list (substring % (match-end 0)))))
              (magit-git-lines "shortlog" "-n" "-s" "-e" "--branches")))

    (define (magit-transient-read-revision prompt initial-input history)
      (magit-completing-read prompt (cons "HEAD" (magit-list-refnames))
                             #f 'any initial-input history
                             (or (magit-branch-or-commit-at-point)
                                 (magit-get-current-branch))))

    ;;----------------------------------------------------------------
    ;; Set - `:185'
    ;;----------------------------------------------------------------

    (cl-defmethod transient-infix-set ((obj magit--git-variable) value)
      (let ((variable (oref obj variable))
            (arg (format "--%s" (oref obj location))))
        (oset obj value value)
        (if (oref obj multi-value)
            (magit-set-all value arg variable)
            (magit-set value arg variable))
        (magit-refresh)
        (unless (or value (*transient--prefix*))
          (message "Unset %s" variable))))

    (cl-defmethod transient-infix-set ((obj magit--git-variable:urls) values)
      (let ((previous (oref obj value))
            (seturl (oref obj seturl-arg))
            (remote (oref (*transient--prefix*) scope)))
        (oset obj value values)
        (for-each
         (lambda (v)
           (magit-call-git "remote" "set-url" seturl "--add" remote v))
         (cl-set-difference values previous ':test equal?))
        (for-each
         (lambda (v)
           (magit-call-git "remote" "set-url" seturl "--delete" remote
                           (concat "^" (regexp-quote v) "$")))
         (cl-set-difference previous values ':test equal?))
        (magit-refresh)))

    ;;----------------------------------------------------------------
    ;; Draw - `:225'
    ;;----------------------------------------------------------------

    (cl-defmethod transient-format-description ((obj magit--git-variable))
      (concat (and (eq? (oref obj location) 'worktree) "worktree's ")
              (or (oref obj description)
                  (oref obj variable))))

    (cl-defmethod transient-format-value ((obj magit--git-variable))
      (cond-let*
        ((oref obj value)
         (let ((value (oref obj value)))
           (if (oref obj multi-value)
               (if (pair? (cdr value))
                   (mapconcat (llama concat "\n     "
                                     (propertize % 'face 'transient-value))
                              value "")
                   (propertize (car value) 'face 'transient-value))
               (propertize (car (split-string value "\n"))
                           'face 'transient-value))))
        ((oref obj default)
         (let* ((default* (oref obj default))
                (default (if (procedure? default*) (default* ) default*)))
           (if (transient-prefer-reading-value)
               (format "unset, using default, which is %s"
                       (propertize default 'face 'transient-value))
               (concat (propertize "default:" 'face 'transient-inactive-value)
                       (propertize default 'face 'transient-value)))))
        (#t
         (propertize "unset" 'face 'transient-inactive-value))))

    (cl-defmethod transient-format-value ((obj magit--git-variable:choices))
      (if (transient-prefer-reading-value)
          (cl-call-next-method)
          (let* ((pair (magit--git-variable-list-choices obj))
                 (fallback (car pair))
                 (choices (cdr pair)))
            (concat
             (propertize "[" 'face 'transient-inactive-value)
             (string-join choices
                          (propertize "|" 'face 'transient-inactive-value))
             (and fallback
                  (propertize "|" 'face 'transient-inactive-value))
             (or fallback "")
             (propertize "]" 'face 'transient-inactive-value)))))

    (define (magit--git-variable-list-choices obj)
      (let* ((choices (oref obj choices))
             (value (oref obj value))
             (location (oref obj location)))
        (when (procedure? choices)
          (set! choices (choices)))
        (cons
         (cond-let*
           ;; The clauses are Emacs's binding clauses: each test is a
           ;; *binding* whose value must be non-nil for the clause to
           ;; run, which is what stops a "global:" prefix appearing
           ;; for a variable that has no global value.
           (#(_ (eq? location 'worktree))
            #(local (magit--git-variable-get obj "--local"))
            (propertize (concat "local:" local)
                        'face (cond (value 'transient-inactive-value)
                                    ((member local choices) 'transient-value)
                                    (else 'font-lock-warning-face))))
           (#(_ (not (eq? location 'global)))
            #(global (magit--git-variable-get obj "--global"))
            (propertize (concat "global:" global)
                        'face (cond (value 'transient-inactive-value)
                                    ((member global choices) 'transient-value)
                                    (else 'font-lock-warning-face))))
           (#(fallback* (oref obj fallback))
            #(fallback (magit-get fallback*))
            (propertize (concat fallback* ":" fallback)
                        'face (if value
                                  'transient-inactive-value
                                  'transient-value)))
           (#(default* (oref obj default))
            #(default (if (procedure? default*) (default* obj) default*))
            (propertize (if (procedure? default*)
                            (concat "dwim:" default)
                            (concat "default:" default))
                        'face (if value
                                  'transient-inactive-value
                                  'transient-value)))
           (#t #f))
         (mapcar (lambda (choice)
                   (propertize choice
                               'face (if (equal? choice value)
                                         (if (member choice choices)
                                             'transient-value
                                           'font-lock-warning-face)
                                         'transient-inactive-value)))
                 (if (and value (not (member value choices)))
                     (cons value choices)
                     choices)))))

    ))
