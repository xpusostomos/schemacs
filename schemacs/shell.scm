(define-library (schemacs shell)
  ;; GNU Emacs's `lisp/shell.el', specialized comint mode for an inferior
  ;; shell, ported in the file's order.
  ;;
  ;; Named gaps, all on paths that need packages this tree does not have:
  ;;   * input fontification (`comint-fontify-input-mode' and the
  ;;     indirect-buffer setup) - `shell-fontify-input-enable' is carried
  ;;     but the mode is not started;
  ;;   * `shell-highlight-undef-mode''s sh-script keyword tables and
  ;;     `comint-indirect-buffer' - the option, faces, cache and matcher
  ;;     are carried, and the mode signals naming sh-script when enabled;
  ;;   * the completion menu-bar items (copy-keymap of a submenu).
  ;;
  ;; The rest is Emacs's, including directory tracking, the completion
  ;; data callbacks, `shell-narrow-to-prompt', `shell-eval-command' and
  ;; the bookmark record.

  (import
    (scheme base)
    (scheme char)
    (only (guile) string-index while catch throw current-module
          hashq-set! hashq-ref caddr cadddr)
    (only (schemacs buffer)
          current-buffer buffer-local-value set-buffer-local-value!
          buffer-name buffer-live-p get-buffer get-buffer-create
          generate-new-buffer-name *case-fold-search* with-current-buffer
          major-mode default-directory call-with-buffer-local)
    (only (schemacs editfns)
          buffer-substring buffer-substring-no-properties
          point point-min point-max goto-char save-excursion eobp bobp bolp eolp
          insert delete-region char-after char-before format message
          line-beginning-position line-end-position forward-line
          field-beginning field-end field-string-no-properties
          insert-and-inherit with-demoted-errors save-restriction widen
          narrow-to-region buffer-string)
    (only (schemacs search)
          string-match match-string match-beginning match-end
          re-search-forward re-search-backward looking-at replace-match
          regexp-quote string-match-p save-match-data set-match-data)
    (only (schemacs subr)
          string-prefix-p string-suffix-p string-trim string-trim-right
          string-lines last butlast delq run-hooks
          add-hook remove-hook ignore-errors user-error with-temp-buffer
          replace-regexp-in-string ignore)
    (only (schemacs fns)
          concat nconc nth nthcdr plist-get mapconcat string-search
          string-lessp string-equal copy-sequence length= make-hash-table
          gethash puthash)
    (only (schemacs core seq) seq-find)
    (only (schemacs core cl-seq) clrhash)
    (only (schemacs data) string-to-number stringp /=)
    (only (schemacs files)
          file-exists-p file-truename expand-file-name insert-file-contents
          write-region locate-user-emacs-file executable-find file-local-name
          read-file-name null-device cd kill-buffer exec-path)
    (only (schemacs fileio)
          file-directory-p file-accessible-directory-p file-executable-p
          file-readable-p file-writable-p file-name-nondirectory
          file-name-directory file-name-absolute-p directory-file-name
          file-name-as-directory substitute-in-file-name)
    (only (schemacs diredc) file-attributes directory-files-and-attributes
          file-name-all-completions)
    (only (schemacs xdisp) file-remote-p)
    (only (schemacs minibuf) try-completion all-completions test-completion)
    (only (schemacs minibuffer)
          completion-in-region complete-with-action completion-file-name-table
          completion-table-with-quoting read-buffer completing-read
          *completion-at-point-functions*)
    (only (schemacs comint)
          comint-mode comint-mode-map comint-check-proc
          make-comint-in-buffer comint-send-string
          comint-bol comint-line-beginning-position
          comint-arguments comint-substitute-in-file-name
          comint-match-partial-filename comint-filename-completion
          comint-completion-at-point comint-c-a-p-replace-by-expanded-history
          comint-read-input-ring comint-write-input-ring
          comint-previous-prompt comint-next-prompt
          comint-directory comint-file-name-quote-list comint-quote-filename
          comint-file-name-chars comint-file-name-prefix
          comint-completion-addsuffix comint-completion-fignore
          comint-dynamic-complete-functions comint-unquote-function
          comint-requote-function comint-input-autoexpand
          comint-input-ring comint-input-ring-size comint-input-ring-file-name
          comint-input-ring-file-prefix comint-preoutput-filter-functions
          comint-prompt-regexp set!comint-prompt-regexp
          comint-use-prompt-regexp set!comint-use-prompt-regexp
          comint-get-old-input set!comint-get-old-input
          set!comint-completion-fignore set!comint-delimiter-argument-list
          set!comint-file-name-chars set!comint-file-name-quote-list
          set!comint-file-name-prefix
          set!comint-dynamic-complete-functions set!comint-unquote-function
          set!comint-requote-function set!comint-input-autoexpand
          set!comint-input-ring-size set!comint-input-ring-file-name
          set!comint-input-ring-file-prefix
          set!comint-preoutput-filter-functions
          *comint-preoutput-filter-functions* *comint-input-filter-functions*)
    (only (schemacs pcomplete)
          pcomplete-completions-at-point pcomplete-here pcomplete-entries
          pcomplete-match
          set!pcomplete-parse-arguments-function
          set!pcomplete-termination-string
          set!pcomplete-command-completion-function
          set!pcomplete-default-completion-function
          set!pcomplete-remote-file-ignore)
    (only (schemacs simple) fundamental-mode *this-command* string-empty-p)
    (only (schemacs command) define-command define-alias call-interactively
          current-prefix-arg prefix-numeric-value)
    (only (schemacs syntax) skip-chars-forward skip-chars-backward
          skip-syntax-forward skip-syntax-backward)
    (only (schemacs cmds) forward-char backward-char delete-char)
    (only (schemacs process)
          get-buffer-process process-command process-mark process-live-p
          set-process-sentinel process-sentinel process-filter
          set-process-filter process-send-string accept-process-output
          get-process process-buffer)
    (only (schemacs window) display-buffer display-buffer--same-window-action
          pop-to-buffer)
    (only (schemacs frame) window-minibuffer-p)
    (only (schemacs faces) defface)
    (only (schemacs textprop) put-text-property get-text-property
          get-char-property text-property-any next-single-property-change)
    (only (schemacs env) getenv setenv *process-environment*)
    (only (schemacs custom) define-custom)
    (only (schemacs symbol-props) put)
    (only (schemacs core subr-x) string-chop-newline)
    (only (schemacs textmodes paragraphs) set!paragraph-start
          set!paragraph-separate)
    (only (schemacs keyboard) sit-for)
    (only (schemacs marker) set-marker)
    (only (schemacs core derived) define-derived-mode derived-mode-p)
    (only (schemacs callproc) shell-file-name)
    (only (schemacs dispnew) ding sleep-for)
    (only (schemacs core ring) ring-empty-p ring-length ring-ref)
    (only (schemacs bookmark) bookmark-prop-get)
    (only (schemacs font-lock) font-lock-add-keywords font-lock-remove-keywords
          font-lock-flush set!font-lock-defaults!)
    (only (schemacs keymap) make-sparse-keymap define-key)
    (only (schemacs character) kbd)
        (only (schemacs core easy-mmode) define-minor-mode))

  (export
   shell-dumb-shell-regexp shell-prompt-pattern shell-completion-fignore
   shell-delimiter-argument-list shell-file-name-chars
   shell-file-name-quote-list shell-dynamic-complete-functions
   shell-command-regexp shell-command-separator-regexp
   shell-completion-execonly shell-popd-regexp shell-pushd-regexp
   shell-pushd-tohome shell-pushd-dextract shell-pushd-dunique
   shell-cd-regexp shell-chdrive-regexp shell-dirtrack-verbose
   explicit-shell-file-name explicit-csh-args explicit-bash-args
   shell-input-autoexpand shell-fontify-input-enable
   shell-indirect-setup-hook shell-highlight-undef-enable shell-dirstack
   shell-last-dir shell-dirstack-query shell-has-auto-cd
   shell-get-old-input-include-continuation-lines shell-kill-buffer-on-exit
   shell-mode-map shell-mode-hook shell-font-lock-keywords shell--start-prog
   shell-history-file-name shell-mode shell-filter-ctrl-a-ctrl-b
   shell-filter-ring-bell shell-apply-ansi-color shell-reapply-ansi-color
   shell-write-history-on-exit shell-command-mode shell
   shell--unquote-argument shell--requote-argument
   shell--parse-pcomplete-arguments shell-get-old-input
   split-string-shell-command shell-command-completion-function
   shell-completion-vars shell-indirect-setup-hook shell-dirtrack-mode
   shell-dirtrack-mode-variable shell-highlight-undef-mode-variable
   shell-directory-tracker shell-unquote-argument shell-process-popd
   shell-prefixed-directory-name shell-process-cd shell-process-pushd
   shell-extract-num shell-cd shell-resync-dirs shell-dirstack-message
   shell-snarf-envar shell-copy-environment-variable shell-forward-command
   shell-backward-command shell-dynamic-complete-command
   shell-command-completion shell--command-completion-data
   shell-dynamic-complete-filename shell-filename-completion
   shell-match-partial-variable shell-dynamic-complete-environment-variable
   shell-environment-variable-completion
   shell-c-a-p-replace-by-expanded-directory shell-replace-by-expanded-directory
   shell--prompt-begin-position shell--prompt-end-position
   shell-narrow-to-prompt shell-eval-command
   shell-highlight-undef-aliases shell-highlight-undef-defined-face
   shell-highlight-undef-undefined-face shell-highlight-undef-alias-face
   shell-highlight-undef-remote-file-name-inhibit-cache
   shell-highlight-undef-keywords shell-highlight-undef-matcher
   shell-highlight-undef-mode shell-highlight-undef-mode-restart
   shell-bookmark-name-function shell-bookmark-name-from-default-directory
   shell-bookmark-name-from-buffer-name shell-bookmark-defaults-function
   shell-bookmark-defaults shell-bookmark-make-record
   shell-bookmark-jump shell-bookmark-jump-non-essential)

  (begin
    (define-custom *shell-dumb-shell-regexp* "cmd\\(proxy\\)?\\.exe"
      "Regexp to match shells that don't save their command history."
      :type 'regexp :group 'shell)
    (define-custom *shell-prompt-pattern* "^[^#$%>\n]*[#$%>] *"
      "Regexp to match prompts in the inferior shell."
      :type 'regexp :group 'shell)
    (define-custom *shell-completion-fignore* '()
      "List of suffixes to be disregarded during file/command completion."
      :type '(repeat string) :group 'shell)
    (define-custom *shell-delimiter-argument-list*
      (list #\| #\& #\< #\> #\( #\) #\;)
      "List of characters to recognize as separate arguments."
      :type '(repeat character) :group 'shell)
    (define-custom *shell-file-name-chars*
      "[]~/A-Za-z0-9+@:_.$#%,={}-"
      "String of characters valid in a file name."
      :type 'string :group 'shell)
    (define-custom *shell-file-name-quote-list*
      (append (*shell-delimiter-argument-list*)
              (list #\space #\$ #\* #\! #\" #\' #\` #\# #\\))
      "List of characters to quote when in a file name."
      :type '(repeat character) :group 'shell)
    (define *shell-dynamic-complete-functions*
      (make-parameter '()))
    (define-custom *shell-command-regexp* "[^;&|\n]+"
      "Regexp to match a single command within a pipeline."
      :type 'regexp :group 'shell)
    (define-custom *shell-command-separator-regexp* "[;&|\n \t]*"
      "Regexp to match a single command within a pipeline."
      :type 'regexp :group 'shell)
    (define-custom *shell-completion-execonly* #t
      "If non-nil, use executable files only for completion candidates."
      :type 'boolean :group 'shell)
    (define-custom *shell-popd-regexp* "popd"
      "Regexp to match subshell commands equivalent to popd."
      :type 'regexp :group 'shell-directories)
    (define-custom *shell-pushd-regexp* "pushd"
      "Regexp to match subshell commands equivalent to pushd."
      :type 'regexp :group 'shell-directories)
    (define-custom *shell-pushd-tohome* #f
      "If non-nil, make pushd with no arg behave as \"pushd ~\" (like cd)."
      :type 'boolean :group 'shell-directories)
    (define-custom *shell-pushd-dextract* #f
      "If non-nil, make \"pushd +n\" pop the nth dir to the stack top."
      :type 'boolean :group 'shell-directories)
    (define-custom *shell-pushd-dunique* #f
      "If non-nil, make pushd only add unique directories to the stack."
      :type 'boolean :group 'shell-directories)
    (define-custom *shell-cd-regexp* "cd"
      "Regexp to match subshell commands equivalent to cd."
      :type 'regexp :group 'shell-directories)
    (define-custom *shell-chdrive-regexp* #f
      "If non-nil, is regexp used to track drive changes."
      :type '(choice regexp (const nil)) :group 'shell-directories)
    (define-custom *shell-dirtrack-verbose* #t
      "If non-nil, show the directory stack following directory change."
      :type 'boolean :group 'shell-directories)
    (define-custom *explicit-shell-file-name* #f
      "If non-nil, the file name to use for explicitly requested inferior shells."
      :type '(choice (const :tag "Default" nil) file) :group 'shell)
    (define-custom *explicit-csh-args* '("-i")
      "Args passed to inferior shell by \\[shell], if the shell is csh."
      :type '(repeat string) :group 'shell)
    (define-custom *explicit-bash-args* '("--noediting" "-i")
      "Args passed to inferior shell by \\[shell], if the shell is bash."
      :type '(repeat string) :group 'shell)
    (define-custom *shell-input-autoexpand* 'history
      "If non-nil, expand input command history references on completion."
      :type '(choice (const :tag "off" nil) (const input) (const history)
                     (const :tag "on" t))
      :group 'shell)
    (define-custom *shell-fontify-input-enable* #t
      "Enable fontification of input in shell buffers."
      :type 'boolean :group 'shell :version "29.1")
    (define-custom *shell-indirect-setup-hook* '()
      "Hook run in an indirect buffer for input fontification."
      :type 'hook :group 'shell :version "29.1")
    (define-custom *shell-highlight-undef-enable* #f
      "Enable highlighting of undefined commands in shell buffers."
      :type 'boolean :group 'shell :version "29.1")
    (define-custom *shell-get-old-input-include-continuation-lines* #f
      "Whether `shell-get-old-input' includes \\ lines."
      :type 'boolean :group 'shell :version "30.1")
    (define-custom *shell-kill-buffer-on-exit* #f
      "Kill a shell buffer after the shell process terminates."
      :type 'boolean :group 'shell :version "29.1")

    (define (shell-dirstack)
      (buffer-local-value (current-buffer) 'shell-dirstack '()))
    (define (set!shell-dirstack v)
      (set-buffer-local-value! (current-buffer) 'shell-dirstack v))
    (define (shell-last-dir)
      (buffer-local-value (current-buffer) 'shell-last-dir #f))
    (define (set!shell-last-dir v)
      (set-buffer-local-value! (current-buffer) 'shell-last-dir v))
    (define (shell-dirstack-query)
      (buffer-local-value (current-buffer) 'shell-dirstack-query #f))
    (define (set!shell-dirstack-query v)
      (set-buffer-local-value! (current-buffer) 'shell-dirstack-query v))
    (define (shell-has-auto-cd)
      (buffer-local-value (current-buffer) 'shell-has-auto-cd
                          (*shell-has-auto-cd*)))
    (define (set!shell-has-auto-cd v)
      (set-buffer-local-value! (current-buffer) 'shell-has-auto-cd v))
    (define-custom *shell-has-auto-cd* #f
      "If non-nil, `shell-mode' handles implicit \"cd\" commands."
      :type 'boolean :group 'shell-directories :version "28.1")
    (define (shell-history-file-name)
      (buffer-local-value (current-buffer) 'shell-history-file-name
                          (*shell-history-file-name*)))
    (define (set!shell-history-file-name v)
      (set-buffer-local-value! (current-buffer) 'shell-history-file-name v))
    (define-custom *shell-history-file-name* #f
      "The history file name used in `shell-mode'."
      :type '(choice (const :tag "Default" nil) (const :tag "Suppress" t) file)
      :version "30.1")
    (define (shell--start-prog)
      (buffer-local-value (current-buffer) 'shell--start-prog #f))
    (define (set!shell--start-prog v)
      (set-buffer-local-value! (current-buffer) 'shell--start-prog v))
    (define (shell-bookmark-jump-non-essential)
      (buffer-local-value (current-buffer) 'shell-bookmark-jump-non-essential #f))
    (define (set!shell-bookmark-jump-non-essential v)
      (set-buffer-local-value! (current-buffer) 'shell-bookmark-jump-non-essential v))

    (define shell-mode-map (make-sparse-keymap))
    (define shell-repeat-map (make-sparse-keymap))
    (define-custom *shell-mode-hook* '()
      "Hook for customizing Shell mode."
      :type 'hook :group 'shell)
    (define *shell-font-lock-keywords*
      (list (list "[ \t]\\([+-][^ \t\n]+\\)" 1 'font-lock-comment-face)
            (cons "^[^ \t\n]+:.*" 'font-lock-string-face)
            (cons "^\\[[1-9][0-9]*\\]" 'font-lock-string-face)))

    (define (shell--unquote&requote-argument qstr . rest)
      ;; GNU Emacs's `shell--unquote&requote-argument' (`shell.el:440').
      ;;--------------------------------------------------------------
      (let ((upos (if (pair? rest) (or (car rest) 0) 0))
            (qpos 0) (dquotes #f) (ustrs '()) (qupos #f)
            (re (concat
                 "[\"']"
                 "\\$\\(?:\\([[:alpha:]][[:alnum:]]*\\)"
                 "\\|{\\(?1:[^{}]+\\)}\\)"
                 (if (comint-file-name-quote-list)
                     "\\|\\\\\\(.\\)"
                     ""))))
        (letrec ((push
                  (lambda (str end)
                    (set! ustrs (cons str ustrs))
                    (set! upos (- upos (string-length str)))
                    (unless (or qupos (> upos 0))
                      (set! qupos (if (< end 0) (- end) (+ upos end)))))))
        (let ((match (string-match re qstr qpos)))
          (while match
            (push (substring qstr qpos match) match)
            (cond
             ((match-beginning 2) (push (match-string 2 qstr) (match-end 0)))
             ((match-beginning 1)
              (push (getenv (match-string 1 qstr)) (- (match-end 0))))
             ((char=? (string-ref qstr match) #\")
              (set! dquotes (not dquotes)))
             ((char=? (string-ref qstr match) #\')
              (cond
               (dquotes (push "'" (match-end 0)))
               ((< (+ match 1) (string-length qstr))
                (let ((end (string-match "'" qstr (+ match 1))))
                  (unless end
                    (set! end (string-length qstr))
                    (set-match-data (list match (string-length qstr))))
                  (push (substring qstr (+ match 1) end) end)))
               (else #f)))
             (else
              (error "Unexpected case in shell--unquote&requote-argument!")))
            (set! qpos (match-end 0))
            (set! match (string-match re qstr qpos))))
        (push (substring qstr qpos) (string-length qstr))
        (list (mapconcat (lambda (s) s) (reverse ustrs) "")
              qupos comint-quote-filename))))

    (define (shell--unquote-argument str)
      (car (shell--unquote&requote-argument str)))
    (define (shell--requote-argument upos qstr)
      (let ((res (shell--unquote&requote-argument qstr upos)))
        (cons (nth 1 res) (nth 2 res))))

    (define (shell--parse-pcomplete-arguments)
      "Parse whitespace separated arguments in the current region."
      (let ((begin (save-excursion (shell-backward-command 1) (point)))
            (end (point))
            (begins '()) (args '()))
        (save-excursion
          (goto-char begin)
          (while (< (point) end)
            (skip-chars-forward " \t\n;")
            (set! begins (cons (point) begins))
            (let ((arg '()))
              (while (looking-at
                      (concat
                       "\\(?:[^ \t\n\\\\\"';]+"
                       "\\|'\\([^']*\\)'?"
                       "\\|\"\\(\\(?:[^\"\\]\\|\\\\.\\)*\\)\"?"
                       "\\|\\\\\\(\\(?:.\\|\n\\)?\\)\\)"))
                (goto-char (match-end 0))
                (cond
                 ((match-beginning 3)
                  (set! arg (cons (cond
                                   ((not (comint-file-name-quote-list))
                                    (goto-char (match-beginning 3)) "\\")
                                   ((= (match-beginning 3) (match-end 3)) "\\")
                                   (else (match-string 3)))
                                  arg)))
                 ((match-beginning 2)
                  (set! arg
                        (cons (if (not (comint-file-name-quote-list))
                                  (match-string 2)
                                  (replace-regexp-in-string
                                   "\\\\\\(.\\)" "\\1" (match-string 2)))
                              arg)))
                 ((match-beginning 1)
                  (set! arg (cons (match-string 1) arg)))
                 (else (set! arg (cons (match-string 0) arg)))))
              (set! args (cons (mapconcat (lambda (s) s) (reverse arg) "") args))))
          (cons (reverse args) (reverse begins)))))

    (define (shell-get-old-input)
      "Default for `comint-get-old-input' in `shell-mode'."
      (let ((field-prop #f) (bof #f))
        (if (and (not (comint-use-prompt-regexp))
                 (begin
                   (set! bof (field-beginning))
                   (set! field-prop (get-char-property bof 'field))
                   (not field-prop)))
            (field-string-no-properties bof)
            (begin
              (comint-bol #f)
              (let ((start (point)))
                (cond ((or (comint-use-prompt-regexp) (eq? field-prop 'output))
                       (goto-char (line-end-position))
                       (when (*shell-get-old-input-include-continuation-lines*)
                         (while (and (not (eobp))
                                     (eqv? (char-before) #\\))
                           (goto-char (line-end-position 2)))))
                      (else (goto-char (field-end))))
                (buffer-substring-no-properties start (point)))))))

    (define (split-string-shell-command string)
      "Split STRING (a shell command) into a list of strings."
      (with-temp-buffer
        (insert string)
        (call-with-buffer-local
         'comint-file-name-quote-list (*shell-file-name-quote-list*)
         (lambda () (car (shell--parse-pcomplete-arguments))))))

    (define (shell-command-completion-function)
      "Completion function for shell command names."
      (if (pcomplete-match "/")
          (pcomplete-here (pcomplete-entries #f
                                            (if (*shell-completion-execonly*)
                                                file-executable-p
                                                #f)))
          (pcomplete-here (nth 2 (shell--command-completion-data)))))

    (define (shell-completion-vars)
      "Setup completion vars for `shell-mode' and `read-shell-command'."
      (set!comint-completion-fignore (*shell-completion-fignore*))
      (set!comint-delimiter-argument-list (*shell-delimiter-argument-list*))
      (set!comint-file-name-chars (*shell-file-name-chars*))
      (set!comint-file-name-quote-list (*shell-file-name-quote-list*))
      (set!comint-file-name-prefix (or (file-remote-p (default-directory)) ""))
      (set!comint-dynamic-complete-functions (*shell-dynamic-complete-functions*))
      (set!comint-unquote-function shell--unquote-argument)
      (set!comint-requote-function shell--requote-argument)
      (set!pcomplete-parse-arguments-function shell--parse-pcomplete-arguments)
      (set!pcomplete-termination-string
       (let ((suffix (comint-completion-addsuffix)))
         (cond ((not suffix) "")
               ((string? suffix) suffix)
               ((not (pair? suffix)) " ")
               (else (cdr suffix)))))
      (set!pcomplete-command-completion-function shell-command-completion-function)
      (set!pcomplete-default-completion-function ignore)
      (set!pcomplete-remote-file-ignore
       (not (file-remote-p (default-directory))))
      (set!comint-input-autoexpand (*shell-input-autoexpand*))
      (add-hook *completion-at-point-functions*
                comint-completion-at-point #f #t))

    (put 'shell-mode 'mode-class 'special)

    (define (shell-indirect-setup-hook)
      "Run `shell-indirect-setup-hook'."
      (run-hooks (*shell-indirect-setup-hook*)))

    (define (shell-apply-ansi-color beg end face)
      "Apply FACE as the ansi-color face for the text between BEG and END."
      (when face
        (put-text-property beg end 'ansi-color-face face)
        (put-text-property beg end 'font-lock-face face)))

    (define (shell-reapply-ansi-color)
      "Reapply ansi-color faces to the existing contents of the buffer."
      (save-restriction
        (widen)
        (let* ((pos (point-min))
               (end (or (next-single-property-change pos 'ansi-color-face)
                        (point-max))))
          (while end
            (let ((face (get-text-property pos 'ansi-color-face)))
              (when face
                (put-text-property pos (or end (point-max))
                                   'font-lock-face face)))
            (set! pos end)
            (set! end (next-single-property-change pos 'ansi-color-face))))))

    (define (shell-filter-ctrl-a-ctrl-b string)
      "Remove `^A' and `^B' characters from comint output."
      (if (string-match "[\x01\x02]" string)
          (replace-regexp-in-string "[\x01\x02]" "" string #t #t)
          string))

    (define (shell-filter-ring-bell string)
      "Call `ding' if STRING contains a \"^G\" character."
      (when (string-search "\a" string)
        (ding))
      string)

    (define (shell-write-history-on-exit process event)
      "Called when the shell process is stopped."
      (comint-write-input-ring)
      (let ((buf (process-buffer process)))
        (when (buffer-live-p buf)
          (with-current-buffer buf
            (insert (format "\nProcess %s %s\n" process event))))))

    (define-derived-mode (shell-mode comint-mode "Shell"
                                    shell-mode-map *shell-mode-hook*)
      "Major mode for interacting with an inferior shell."
      ;; Input fontification is not carried: `comint-fontify-input-mode'
      ;; and the indirect setup live in the unported part of comint.
      (set!comint-prompt-regexp (*shell-prompt-pattern*))
      (shell-completion-vars)
      (set!paragraph-separate "\\'")
      (set!paragraph-start (comint-prompt-regexp))
      (set!font-lock-defaults! (list *shell-font-lock-keywords* #t))
      (set-buffer-local-value! (current-buffer) 'bookmark-make-record-function
                               shell-bookmark-make-record)
      (set!shell-dirstack '())
      (set!shell-last-dir #f)
      (set!comint-get-old-input shell-get-old-input)
      ;; Emacs sets `scroll-conservatively' to 101 here so the last line
      ;; of output stays at the window bottom; this renderer keeps that
      ;; policy in `scroll-to-cursor!' and has no such variable.
      (shell-dirtrack-mode 1)
      (set-buffer-local-value! (current-buffer) 'ansi-color-apply-face-function
                               shell-apply-ansi-color)
      (shell-reapply-ansi-color)
      (set-buffer-local-value! (current-buffer) 'list-buffers-directory
                               (expand-file-name (default-directory)))
      (when (ring-empty-p (comint-input-ring))
        (let* ((shell (or (shell--start-prog) ""))
               (hfile (let ((h (shell-history-file-name)))
                        (cond ((string? h) h)
                              ((not h) (getenv "HISTFILE"))
                              (else #f)))))
          (when (and (string? hfile) (string-equal hfile ""))
            (set! hfile #f))
          (unless hfile
            (set! hfile
                  (cond ((string-equal shell "bash") "~/.bash_history")
                        ((string-equal shell "ksh") "~/.sh_history")
                        ((string-equal shell "zsh") "~/.zsh_history")
                        (else "~/.history"))))
          (when (stringp hfile)
            (let ((hsize (getenv "HISTSIZE")))
              (when (stringp hsize)
                (let ((n (string-to-number hsize)))
                  (when (and (integer? n) (> n 0))
                    (set!comint-input-ring-size n)))))
            (set!comint-input-ring-file-name hfile))
          (when (and (comint-input-ring-file-name)
                     (or (string-equal (comint-input-ring-file-name) "")
                         (string-equal (file-truename (comint-input-ring-file-name))
                                       (file-truename null-device))))
            (set!comint-input-ring-file-name #f))
          (when (and (comint-input-ring-file-name)
                     (string-match (*shell-dumb-shell-regexp*) shell))
            (set-process-sentinel (get-buffer-process (current-buffer))
                                  shell-write-history-on-exit))
          (set!shell-dirstack-query
           (cond ((string-equal shell "sh") "pwd")
                 ((string-equal shell "ksh") "echo $PWD ~-")
                 ((string-equal shell "bash") "command dirs")
                 ((string-equal shell "zsh") "dirs -l")
                 (else "dirs")))
          (when (string-equal shell "bash")
            (add-hook *comint-preoutput-filter-functions*
                      shell-filter-ctrl-a-ctrl-b #f #t))
          (when (string-equal shell "zsh")
            (set!comint-input-ring-file-prefix
             ": [[:digit:]]+:[[:digit:]]+;")))
        (comint-read-input-ring #t)))

    (define-derived-mode (shell-command-mode comint-mode "Shell"
                                            #f #f)
      "Major mode for the output of asynchronous `shell-command'."
      (set!font-lock-defaults! (list *shell-font-lock-keywords* #t))
      (set-buffer-local-value! (current-buffer) 'ansi-color-apply-face-function
                               shell-apply-ansi-color)
      (set-buffer-local-value! (current-buffer) 'list-buffers-directory
                               (expand-file-name (default-directory))))

    (define-command (shell . rest)
      "Run an inferior shell, with I/O through BUFFER (which defaults to `*shell*')."
      (interactive
       (let* ((buffer (and (current-prefix-arg)
                           (read-buffer "Shell buffer: "
                                        (if (and (eq? (major-mode) 'shell-mode)
                                                 (not (get-buffer-process
                                                       (current-buffer))))
                                            (buffer-name)
                                            (generate-new-buffer-name "*shell*")))))
              (buf (if (or buffer (not (derived-mode-p 'shell-mode))
                           (comint-check-proc (current-buffer)))
                       (get-buffer-create (or buffer "*shell*"))
                       (current-buffer))))
         (with-current-buffer buf
           (list buffer
                 ;; Remote shells are not carried: `file-remote-p' answers
                 ;; #f here (no file-name handlers).
                 #f))))
      (let ((buffer (and (pair? rest) (car rest)))
            (file-name (and (pair? rest) (pair? (cdr rest)) (cadr rest))))
      (set! buffer (if (or buffer (not (derived-mode-p 'shell-mode))
                           (comint-check-proc (current-buffer)))
                       (get-buffer-create (or buffer "*shell*"))
                       (current-buffer)))
      (pop-to-buffer buffer
                     (append display-buffer--same-window-action
                             '((category . comint))))
      (when file-name
        (set-buffer-local-value! buffer 'explicit-shell-file-name file-name))
      (unless (comint-check-proc buffer)
        (let* ((prog (or (buffer-local-value buffer 'explicit-shell-file-name #f)
                         (*explicit-shell-file-name*)
                         (getenv "ESHELL") shell-file-name))
               (name (file-name-nondirectory prog))
               (startfile (concat "~/.emacs_" name))
               (xargs-name (cond ((string-equal name "csh") (*explicit-csh-args*))
                                 ((string-equal name "bash") (*explicit-bash-args*))
                                 (else '("-i"))))
               (start-point (with-current-buffer buffer (point))))
          (unless (file-exists-p startfile)
            (set! startfile (locate-user-emacs-file
                             (concat "init_" name ".sh"))))
          (with-current-buffer buffer
            (set!shell--start-prog (file-name-nondirectory prog)))
          (apply make-comint-in-buffer "shell" buffer prog #f
                 (if xargs-name xargs-name '("-i")))
          (with-current-buffer buffer
            (shell-mode)
            (when (file-exists-p startfile)
              (while (= start-point (point))
                (sleep-for 0.1))
              (shell-eval-command
               (with-temp-buffer
                 (insert-file-contents startfile)
                 (buffer-string)))))))
      (when (*shell-kill-buffer-on-exit*)
        (let* ((buffer (current-buffer))
               (process (get-buffer-process buffer))
               (sentinel (process-sentinel process)))
          (set-process-sentinel
           process
           (lambda (proc event)
             (when sentinel (sentinel proc event))
             (unless (process-live-p proc)
               (kill-buffer buffer))))))
      buffer))

    (define-minor-mode shell-dirtrack-mode
      "Toggle directory tracking in this shell buffer (Shell Dirtrack mode)."
      :lighter nil
      (set-buffer-local-value! (current-buffer) 'list-buffers-directory
                               (if (shell-dirtrack-mode-variable)
                                   (default-directory)
                                   #f))
      (if (shell-dirtrack-mode-variable)
          (add-hook *comint-input-filter-functions*
                    shell-directory-tracker #f #t)
          (remove-hook *comint-input-filter-functions*
                       shell-directory-tracker #t)))

    (define (shell-directory-tracker str)
      "Tracks cd, pushd and popd commands issued to the shell."
      (when (shell-dirtrack-mode-variable)
        (ignore-errors
         
           (let* ((start (begin (string-match
                                 (concat "^" (*shell-command-separator-regexp*))
                                 str)
                                (match-end 0)))
                  (end #f) (cmd #f) (arg1 #f) (cmd-subst-fn #f))
             (while (string-match (*shell-command-regexp*) str start)
               (set! end (match-end 0))
               (set! cmd (comint-arguments (substring str start end) 0 0))
               (set! arg1 (comint-arguments (substring str start end) 1 1))
               (if arg1 (set! arg1 (shell-unquote-argument arg1)))
               (when (shell-has-auto-cd)
                 (set! cmd-subst-fn (comint-substitute-in-file-name cmd)))
               (cond
                ((string-match
                  (concat "\\`\\(" (*shell-popd-regexp*) "\\)\\($\\|[ \t]\\)")
                  cmd)
                 (shell-process-popd
                  (comint-substitute-in-file-name (or arg1 ""))))
                ((string-match
                  (concat "\\`\\(" (*shell-pushd-regexp*) "\\)\\($\\|[ \t]\\)")
                  cmd)
                 (shell-process-pushd
                  (comint-substitute-in-file-name (or arg1 ""))))
                ((string-match
                  (concat "\\`\\(" (*shell-cd-regexp*) "\\)\\($\\|[ \t]\\)")
                  cmd)
                 (shell-process-cd
                  (comint-substitute-in-file-name (or arg1 ""))))
                ((and (*shell-chdrive-regexp*)
                      (string-match
                       (concat "\\`\\(" (*shell-chdrive-regexp*)
                               "\\)\\($\\|[ \t]\\)")
                       cmd))
                 (shell-process-cd
                  (comint-substitute-in-file-name cmd)))
                ((and (shell-has-auto-cd)
                      cmd-subst-fn (file-directory-p cmd-subst-fn))
                 (shell-process-cd cmd-subst-fn)))
               (set! start (begin (string-match
                                   (*shell-command-separator-regexp*) str end)
                                  (match-end 0))))))))

    (define (shell-unquote-argument string)
      "Remove all kinds of shell quoting from STRING."
      (save-match-data
        
          (let* ((idx 0) (next #f) (inside #f)
                 (quote-chars
                  (if (string-match
                       (*shell-dumb-shell-regexp*)
                       (file-name-nondirectory
                        (car (process-command (get-buffer-process
                                               (current-buffer))))))
                      "['`\"]"
                      "[\\'`\"]")))
            (while (and (< idx (string-length string))
                        (set! next (string-match quote-chars string next)))
              (cond ((char=? (string-ref string next) #\\)
                     (set! string (replace-match "" #f #f string))
                     (set! next (+ next 1)))
                    ((and inside (char=? (string-ref string next) inside))
                     (set! string (replace-match "" #f #f string))
                     (set! inside #f))
                    (inside (set! next (+ next 1)))
                    (else
                     (set! inside (string-ref string next))
                     (set! string (replace-match "" #f #f string)))))
            string)))

    (define (shell-process-popd arg)
      (let ((num (or (shell-extract-num arg) 0)))
        (cond ((and num (= num 0) (pair? (shell-dirstack)))
               (shell-cd (shell-prefixed-directory-name (car (shell-dirstack))))
               (set!shell-dirstack (cdr (shell-dirstack)))
               (shell-dirstack-message))
              ((and num (> num 0) (<= num (length (shell-dirstack))))
               (let* ((ds (cons #f (shell-dirstack)))
                      (cell (list-tail ds (- num 1))))
                 (set-cdr! cell (cdr (cdr cell)))
                 (set!shell-dirstack (cdr ds))
                 (shell-dirstack-message)))
              (else (error "Couldn't popd")))))

    (define (shell-prefixed-directory-name dir)
      (if (= (string-length (comint-file-name-prefix)) 0)
          dir
          (if (file-name-absolute-p dir)
              (concat (comint-file-name-prefix) (file-local-name dir))
              (expand-file-name dir))))

    (define (shell-process-cd arg)
      (let ((new-dir (cond ((zero? (string-length arg))
                            (concat (comint-file-name-prefix) "~"))
                           ((string-equal "-" arg) (shell-last-dir))
                           (else (shell-prefixed-directory-name arg)))))
        (set!shell-last-dir (default-directory))
        (shell-cd new-dir)
        (shell-dirstack-message)))

    (define (shell-process-pushd arg)
      (let ((num (shell-extract-num arg)))
        (cond ((zero? (string-length arg))
               (cond ((*shell-pushd-tohome*)
                      (shell-process-pushd
                       (concat (comint-file-name-prefix) "~")))
                     ((pair? (shell-dirstack))
                      (let ((old (default-directory)))
                        (shell-cd (car (shell-dirstack)))
                        (set!shell-dirstack (cons old (cdr (shell-dirstack))))
                        (shell-dirstack-message)))
                     (else (message "Directory stack empty."))))
              ((number? num)
               (cond ((> num (length (shell-dirstack)))
                      (message "Directory stack not that deep."))
                     ((= num 0) (error "Couldn't cd"))
                     ((*shell-pushd-dextract*)
                      (let ((dir (nth (- num 1) (shell-dirstack))))
                        (shell-process-popd arg)
                        (shell-process-pushd (default-directory))
                        (shell-cd dir)
                        (shell-dirstack-message)))
                     (else
                      (let* ((ds (cons (default-directory) (shell-dirstack)))
                             (dslen (length ds))
                             (front (list-tail ds num))
                             (back (reverse (list-tail (reverse ds)
                                                       (- dslen num))))
                             (new-ds (append front back)))
                        (shell-cd (car new-ds))
                        (set!shell-dirstack (cdr new-ds))
                        (shell-dirstack-message)))))
              (else
               (let ((old-wd (default-directory)))
                 (shell-cd (shell-prefixed-directory-name arg))
                 (if (or (not (*shell-pushd-dunique*))
                         (not (member old-wd (shell-dirstack))))
                     (set!shell-dirstack (cons old-wd (shell-dirstack))))
                 (shell-dirstack-message))))))

    (define (shell-extract-num str)
      (and (string-match "^\\+[1-9][0-9]*$" str)
           (string-to-number str)))

    (define (shell-cd dir)
      "Do normal `cd' to DIR, and set `list-buffers-directory'."
      (cd dir)
      (when (shell-dirtrack-mode-variable)
        (set-buffer-local-value! (current-buffer) 'list-buffers-directory
                                 (default-directory))))

    (define-command (shell-resync-dirs)
      "Resync the buffer's idea of the current directory stack."
      (interactive '())
      (let* ((lines (reverse
                     (string-lines
                      (string-chop-newline
                       (shell-eval-command
                        (concat (shell-dirstack-query) "\n"))))))
             (dls (or (seq-find file-directory-p lines) (car lines)))
             (dlsl '()) (pos 0) (ds '()))
        (set! dls (string-trim-right dls "[ ]+"))
        (while (string-match "\\(\\S-+\\|\\s-+\\)" dls pos)
          (set! dlsl (cons (match-string 1 dls) dlsl))
          (set! pos (match-end 1)))
        (while (pair? dlsl)
          (let ((newelt "") (tem1 #f) (tem2 #f))
            (while (and (pair? dlsl) (not (string=? newelt "")))
              (set! tem1 (car dlsl)) (set! dlsl (cdr dlsl))
              (set! tem2 (concat (comint-file-name-prefix) tem1 newelt))
              (cond ((file-directory-p tem2)
                     (set! ds (cons tem2 ds))
                     (when (and (pair? dlsl) (string=? " " (car dlsl)))
                       (set! dlsl (cdr dlsl)))
                     (set! newelt #f))
                    (else (set! newelt (concat tem1 newelt)))))))
        (with-demoted-errors "Couldn't cd: %s" #f
          
            (shell-cd (car ds))
            (set!shell-dirstack (cdr ds))
            (set!shell-last-dir (car (shell-dirstack)))
            (shell-dirstack-message))))

    (define-alias dirs shell-resync-dirs)

    (define (shell-dirstack-message)
      (when (*shell-dirtrack-verbose*)
        (let* ((msg "")
               (ds (cons (default-directory) (shell-dirstack)))
               (home (expand-file-name
                      (concat (comint-file-name-prefix) "~/")))
               (homelen (string-length home)))
          (while (pair? ds)
            (let ((dir (car ds)))
              (when (and (>= (string-length dir) homelen)
                         (string=? home (substring dir 0 homelen)))
                (set! dir (concat "~/" (substring dir homelen))))
              (when (and (comint-file-name-prefix)
                         (>= (string-length dir)
                             (string-length (comint-file-name-prefix)))
                         (string=? (comint-file-name-prefix)
                                   (substring dir 0 (string-length
                                                     (comint-file-name-prefix)))))
                (set! dir (substring dir (string-length
                                          (comint-file-name-prefix))))
                (set-car! ds dir))
              (set! msg (concat msg (directory-file-name dir) " "))
              (set! ds (cdr ds))))
          (message "%s" msg))))

    (define (shell-snarf-envar var)
      "Return as a string the shell's value of environment variable VAR."
      (let* ((cmd (format "printenv '%s'\n" var))
             (proc (get-buffer-process (current-buffer)))
             (pmark (process-mark proc)))
        (goto-char pmark)
        (insert cmd)
        (sit-for 0)
        (comint-send-string proc cmd)
        (set-marker pmark (point))
        (let ((pt (point)))
          (insert "\n") (backward-char 1)
          (while (not (looking-at ".+\n"))
            (accept-process-output proc)
            (goto-char pt)))
        (goto-char pmark) (delete-char 1)
        (buffer-substring (match-beginning 0) (- (match-end 0) 1))))

    (define-command (shell-copy-environment-variable variable)
      "Copy the environment variable VARIABLE from the subshell to Emacs."
      (interactive
       (list (completing-read
              "Copy Shell environment variable to Emacs: "
              (map (lambda (x) (substring x 0 (string-search "=" x)))
                   (*process-environment*))
              #f #t)))
      (setenv variable (shell-snarf-envar variable)))

    (define-command (shell-forward-command arg)
      "Move forward across ARG shell command(s). Does not cross lines."
      (interactive (list (if (current-prefix-arg)
                             (prefix-numeric-value (current-prefix-arg))
                             1)))
      (let ((limit (line-end-position))
            (pt (point)))
        (re-search-forward (concat (*shell-command-regexp*)
                                   "\\([;&|][\t ]*\\)+")
                           limit 'move arg)
        (and (/= pt (point))
             (skip-syntax-backward " " pt))))

    (define-command (shell-backward-command arg)
      "Move backward across ARG shell command(s). Does not cross lines."
      (interactive (list (if (current-prefix-arg)
                             (prefix-numeric-value (current-prefix-arg))
                             1)))
      (let ((limit (save-excursion (comint-bol #f) (point))))
        (when (> limit (point))
          (set! limit (line-beginning-position)))
        (skip-syntax-backward " " limit)
        (let ((pt (point)))
          (if (re-search-backward
               (format "[;&|]+[\t ]*\\(%s\\)" (*shell-command-regexp*))
               limit 'move arg)
              (begin (goto-char (match-beginning 1))
                     (skip-chars-forward ";&|")))
          (and (/= pt (point))
               (skip-syntax-forward " " pt)))))

    (define-command (shell-dynamic-complete-command)
      "Dynamically complete the command at point."
      (interactive '())
      (let ((data (shell-command-completion)))
        (if data
            (begin
              (unless (window-minibuffer-p)
                (message "Completing command name..."))
              (completion-in-region (nth 0 data) (nth 1 data) (nth 2 data)))
            #f)))

    (define (shell-command-completion)
      "Return the completion data for the command at point, if any."
      (let ((filename (comint-match-partial-filename)))
        (if (and filename
                 (save-match-data
                    (not (string-match "[~/]" filename)))
                 (eqv? (match-beginning 0)
                       (save-excursion (shell-backward-command 1) (point))))
            (shell--command-completion-data)
            #f)))

    (define (shell--command-completion-data)
      "Return the completion data for the command at point."
      (let* ((filename (or (comint-match-partial-filename) ""))
             (start (if (zero? (string-length filename)) (point)
                        (match-beginning 0)))
             (end (if (zero? (string-length filename)) (point)
                      (match-end 0)))
             (filenondir (file-name-nondirectory filename))
             (path-dirs (cdr (reverse (exec-path))))
             (cwd (file-name-as-directory (expand-file-name
                                           (default-directory))))
             (ignored-extensions
              (and (comint-completion-fignore)
                   (mapconcat (lambda (x) (concat (regexp-quote x) "\\'"))
                              (comint-completion-fignore) "\\|")))
             (dir "") (comps-in-dir '()) (file "") (abs-file-name "")
             (completions '()))
        (while (pair? path-dirs)
          (set! dir (file-name-as-directory
                     (comint-directory (or (car path-dirs) "."))))
          (set! comps-in-dir
                (and (file-accessible-directory-p dir)
                     (catch 'permission-denied
                       (lambda () (file-name-all-completions filenondir dir))
                       (lambda (k v) #f))))
          (while (pair? comps-in-dir)
            (set! file (car comps-in-dir))
            (set! abs-file-name (concat dir file))
            (if (and (not (member file completions))
                     (not (and ignored-extensions
                               (string-match ignored-extensions file)))
                     (or (string-equal dir cwd)
                         (not (file-directory-p abs-file-name)))
                     (or (not (*shell-completion-execonly*))
                         (file-executable-p abs-file-name)))
                (set! completions (cons file completions)))
            (set! comps-in-dir (cdr comps-in-dir)))
          (set! path-dirs (cdr path-dirs)))
        (list start end
              (lambda (string pred action)
                (if (string-search "/" string)
                    (completion-file-name-table string pred action)
                    (complete-with-action action completions string pred)))
              ':exit-function
              (lambda (_string finished)
                (when (memq finished '(sole finished))
                  (if (looking-at " ")
                      (goto-char (match-end 0))
                      (insert " ")))))))

    (define-command (shell-dynamic-complete-filename)
      "Dynamically complete the filename at point."
      (interactive '())
      (let ((data (shell-filename-completion)))
        (if data (apply completion-in-region data) #f)))

    (define (shell-filename-completion)
      "Return the completion data for file name at point, if any."
      (let ((opoint (point))
            (beg (comint-line-beginning-position)))
        (when (save-excursion
                
                  (goto-char (if (re-search-backward "[;|&]" beg #t)
                                 (match-end 0) beg))
                  (re-search-forward "[^ \t][ \t]" opoint #t))
          (comint-filename-completion))))

    (define (shell-match-partial-variable)
      "Return the shell variable at point, or nil if none is found."
      (save-excursion
        
          (if (re-search-backward "[^A-Za-z0-9_{(]" #f 'move)
              (or (looking-at "\\$") (forward-char 1)))
          (if (or (eolp) (looking-at "[^A-Za-z0-9_{($]"))
              #f
              (begin
                (looking-at "\\$?[{(]?[A-Za-z0-9_]*[})]?")
                (buffer-substring (match-beginning 0) (match-end 0))))))

    (define-command (shell-dynamic-complete-environment-variable)
      "Dynamically complete the environment variable at point."
      (interactive '())
      (let ((data (shell-environment-variable-completion)))
        (if data
            (begin
              (unless (window-minibuffer-p)
                (message "Completing variable name..."))
              (completion-in-region (nth 0 data) (nth 1 data) (nth 2 data)))
            #f)))

    (define (shell-environment-variable-completion)
      "Completion data for an environment variable at point, if any."
      (let* ((var (shell-match-partial-variable))
             (end (match-end 0)))
        (when (and var (not (zero? (string-length var)))
                   (char=? (string-ref var 0) #\$))
          (let* ((start (save-excursion
                          
                            (goto-char (match-beginning 0))
                            (looking-at "\\$?[({]*")
                            (match-end 0)))
                 (variables (map (lambda (x)
                                   (substring x 0 (string-search "=" x)))
                                 (*process-environment*)))
                 (suffix (let ((c (char-before start)))
                           (cond ((eqv? c #\{) "}")
                                 ((eqv? c #\() ")")
                                 (else "")))))
            (list start end variables
                  ':exit-function
                  (lambda (s finished)
                    (when (memq finished '(sole finished))
                      (let ((suf (concat suffix
                                         (if (file-directory-p
                                              (comint-directory (getenv s)))
                                             "/"
                                             ""))))
                        (if (looking-at (regexp-quote suf))
                            (goto-char (match-end 0))
                            (insert suf))))))))))

    (define (shell-c-a-p-replace-by-expanded-directory)
      "Expand directory stack reference before point."
      (when (comint-match-partial-filename)
        (save-excursion
          
            (goto-char (match-beginning 0))
            (let ((stack (cons (default-directory) (shell-dirstack)))
                  (index (cond ((looking-at "=-/?")
                                (length (shell-dirstack)))
                               ((looking-at "=\\([0-9]+\\)/?")
                                (string-to-number
                                 (buffer-substring (match-beginning 1)
                                                   (match-end 1))))
                               (else #f))))
              (when index
                (let ((start (match-beginning 0))
                      (end (match-end 0))
                      (replacement (file-name-as-directory (nth index stack))))
                  (lambda ()
                    (cond ((>= index (length stack))
                           (error "Directory stack not that deep"))
                          (else
                           (save-excursion
                             
                               (goto-char start)
                               (insert replacement)
                               (delete-char (- end start))
                           (message "Directory item: %d" index)
                           #t))))))))))

    (define-command (shell-replace-by-expanded-directory)
      "Expand directory stack reference before point."
      (interactive '())
      (let ((f (shell-c-a-p-replace-by-expanded-directory)))
        (if f (f) #f)))

    (define (shell--prompt-begin-position)
      (save-excursion
        
          (let ((old-point (point)))
            (max
             (save-excursion
               
                 (call-interactively comint-previous-prompt)
                 (re-search-backward (comint-prompt-regexp))
                 (point))
             (save-excursion
               
                 (re-search-backward (comint-prompt-regexp))
                 (point))
             (save-excursion
               
                 (call-interactively comint-next-prompt)
                 (re-search-backward (comint-prompt-regexp))
                 (if (<= (point) old-point) (point) (point-min)))))))

    (define (shell--prompt-end-position)
      (save-excursion
        
          (goto-char (shell--prompt-begin-position))
          (comint-next-prompt 1)
          (point)))

    (define-command (shell-narrow-to-prompt)
      "Narrow buffer to the command line at point."
      (interactive '())
      (let ((begin (shell--prompt-begin-position)))
        (narrow-to-region
         begin
         (save-excursion
           
             (goto-char (shell--prompt-end-position))
             (call-interactively comint-next-prompt)
             (if (= begin (shell--prompt-begin-position))
                 (point-max)
                 (shell--prompt-begin-position))))))

    (define (shell-eval-command command)
      "Eval COMMAND in the current shell process and return the result."
      (let* ((proc (get-buffer-process (current-buffer)))
             (old-filter (process-filter proc))
             (result "")
             (prev #f))
        (dynamic-wind
          (lambda () #f)
          (lambda ()
            (set-process-filter
             proc
             (lambda (_proc string) (set! result (concat result string))))
            (process-send-string proc command)
            (while (not (let* ((lines (string-lines result #f #t))
                               (last (car (last lines)))
                               (last-end (if (equal? last "")
                                             last
                                             (substring last (- (string-length last) 1)))))
                          (and (> (length lines) 0)
                               (not (member last '("" "\n")))
                               (not (equal? last-end "\n"))
                               (or (not prev) (not (equal? last prev)))
                               (begin (set! prev last) #t))))
              (accept-process-output proc 0 100)))
          (lambda () (set-process-filter proc old-filter)))
        (replace-regexp-in-string "\n.*\\'" "\n" result)))

    ;; Highlight undefined commands. The option, faces, cache and matcher
    ;; are carried; the mode's sh-script keyword tables and the indirect
    ;; buffer are the named gap, so enabling it reports that.
    (define-custom *shell-highlight-undef-aliases* '()
      "List of shell commands to highlight as a command alias."
      :type '(repeat string) :group 'shell :version "29.1")
    (defface 'shell-highlight-undef-defined-face
      '((t :inherit font-lock-function-name-face))
      "Face used for existing shell commands.")
    (defface 'shell-highlight-undef-undefined-face
      '((t :inherit font-lock-warning-face))
      "Face used for non-existent shell commands.")
    (defface 'shell-highlight-undef-alias-face
      '((t :inherit font-lock-variable-name-face))
      "Face used for shell command aliases.")
    (define-custom *shell-highlight-undef-remote-file-name-inhibit-cache* #f
      "Whether to inhibit cache for fontifying shell commands in remote buffers."
      :type '(choice (const :tag "Do not cache remote executables" t)
                     (const :tag "Cache remote executables" nil)
                     (integer :tag "Cache remote executables with expiration"
                              :value 10))
      :group 'faces :version "29.1")
    (define *shell--highlight-undef-exec-cache* '())
    (define *shell--highlight-undef-face* 'shell-highlight-undef-defined-face)
    (define *shell-highlight-undef-keywords* '())
    (define (shell-highlight-undef-regexp)
      (buffer-local-value (current-buffer) 'shell-highlight-undef-regexp
                          "\\a\\b"))
    (define (set!shell-highlight-undef-regexp v)
      (set-buffer-local-value! (current-buffer) 'shell-highlight-undef-regexp v))

    (define (shell-highlight-undef-matcher end)
      "Matcher used to highlight shell commands up to END."
      (when (re-search-forward (shell-highlight-undef-regexp) end #t)
        (save-match-data
          
            (let ((cmd (match-string 6)))
              (set! *shell--highlight-undef-face*
                    (cond ((member cmd (*shell-highlight-undef-aliases*))
                           'shell-highlight-undef-alias-face)
                          ((file-name-directory cmd)
                           (if (or (file-executable-p cmd)
                                   (file-directory-p cmd))
                               'shell-highlight-undef-defined-face
                               'shell-highlight-undef-undefined-face))
                          ((executable-find cmd)
                           'shell-highlight-undef-defined-face)
                          (else 'shell-highlight-undef-undefined-face)))))
        #t))

    (set! *shell-highlight-undef-keywords*
          (list (list shell-highlight-undef-matcher 6
                      '*shell--highlight-undef-face*)))

    (define-minor-mode shell-highlight-undef-mode
      "Highlight undefined shell commands and aliases."
      :init-value #f
      (when (shell-highlight-undef-mode-variable)
        (error "shell-highlight-undef-mode needs sh-script, which is not ported"))
      (font-lock-flush))

    (define (shell-highlight-undef-mode-restart)
      "If `shell-highlight-undef-mode' is on, restart it."
      (when (shell-highlight-undef-mode-variable)
        (shell-highlight-undef-mode 1)))

    ;; Bookmark support.
    (define-custom *shell-bookmark-name-function* #f
      "Function to generate a shell bookmark name."
      :group 'shell :version "31.1")

    (define (shell-bookmark-name-from-default-directory)
      "Return a `shell-mode' bookmark name based on `default-directory'."
      (format "shell-%s"
              (file-name-nondirectory
               (directory-file-name
                (file-name-directory (default-directory))))))

    (define (shell-bookmark-name-from-buffer-name)
      "Return a `shell-mode' bookmark name based on buffer name."
      (replace-regexp-in-string "<[[:digit:]]+>\\'" "" (buffer-name)))

    (define *shell-bookmark-defaults-function* #f)
    (define (shell-bookmark-defaults)
      "Return bookmark name options for the current `shell-mode' buffer."
      (list ((*shell-bookmark-name-function*))
            (buffer-name)
            (default-directory)))

    (define (shell-bookmark-make-record)
      "Create a bookmark record for the current `shell-mode' buffer."
      (list (cons 'defaults (*shell-bookmark-defaults-function*))
            (cons 'location (default-directory))
            (cons 'shell-file-name
                  (or (buffer-local-value (current-buffer) 'shell-file-name #f)
                      (getenv "SHELL")))
            (cons 'handler shell-bookmark-jump)))

    (set! *shell-bookmark-defaults-function* shell-bookmark-defaults)
    (*shell-bookmark-name-function* shell-bookmark-name-from-default-directory)

    (define *shell-bookmark-jump-non-essential* #f)

    (define-command (shell-bookmark-jump bookmark)
      "Default BOOKMARK handler for shell buffers."
      (interactive '())
      (let* ((bookmark-default-directory (bookmark-prop-get bookmark 'location))
             (default-directory bookmark-default-directory)
             (explicit (bookmark-prop-get bookmark 'shell-file-name))
             (prefix-arg (prefix-numeric-value (current-prefix-arg)))
             (maybe-new-shell (or (= 4 prefix-arg) (= 64 prefix-arg)))
             (shell-buffer-name (car bookmark))
             (shell-buffer-name (if (and maybe-new-shell
                                         (comint-check-proc shell-buffer-name))
                                    (generate-new-buffer-name shell-buffer-name)
                                    shell-buffer-name)))
        (with-current-buffer (get-buffer-create shell-buffer-name)
          (set-buffer-local-value! (current-buffer) 'explicit-shell-file-name
                                   explicit))
        (shell shell-buffer-name)))

    ;; The keymap bindings, after the commands a Scheme keymap holds.
    (define-key shell-mode-map (kbd "C-c C-f") shell-forward-command)
    (define-key shell-mode-map (kbd "C-c C-b") shell-backward-command)
    (define-key shell-mode-map (kbd "TAB") comint-completion-at-point)
    (define-key shell-mode-map (kbd "M-RET") shell-resync-dirs)
    ;; Emacs binds M-? to `comint-dynamic-list-filename-completions',
    ;; which is not ported (the dynamic completion display block).
    (define-key shell-mode-map (kbd "C-x n d") shell-narrow-to-prompt)
    (define-key shell-repeat-map (kbd "C-f") shell-forward-command)
    (define-key shell-repeat-map (kbd "C-b") shell-backward-command)
    (define-key shell-mode-map (kbd "C-c C-z") shell-eval-command)

    (*shell-dynamic-complete-functions*
     (list comint-c-a-p-replace-by-expanded-history
           shell-environment-variable-completion
           shell-command-completion
           shell-c-a-p-replace-by-expanded-directory
           pcomplete-completions-at-point
           shell-filename-completion
           comint-filename-completion))
    )
    )
