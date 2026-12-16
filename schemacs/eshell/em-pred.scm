(define-library (schemacs eshell em-pred)
  ;; GNU Emacs's `lisp/eshell/em-pred.el' in file order.
  ;;
  ;; Named departures:
  ;;   * Options are starred `define-custom` parameters; hooks keep
  ;;     Emacs's unstarred names.  The predicate and modifier alist
  ;;     entries hold Scheme thunks (called at parse time to build the
  ;;     predicate/modifier, matching Emacs's `eval` of the stored sexp);
  ;;     the helper functions are defined before the two alists because
  ;;     their standard expressions build the thunks.
  ;;   * `eshell-parse-modifiers` reads a Scheme datum from the buffer
  ;;     with `read-from-string` and evaluates it in the current module
  ;;     (this tree's reader/evaluator are Scheme's).
  ;;   * `with-electric-help` comes from the partial `(schemacs ehelp)`
  ;;     port; the electric command loop is not carried there.
  ;;   * Error messages use `~a`/`~s` so the tree's reporter renders
  ;;     Emacs's `%s`/`%c` text.

  (import
    (scheme base)
    (scheme eval)
    (scheme char)
    (only (guile) while catch throw current-module logand)
    (only (schemacs custom) define-custom defgroup)
    (only (schemacs core syntax-macros) when-e unless-e cond-e dolist)
    (only (schemacs core easy-mmode) define-minor-mode)
    (only (schemacs keymap) defvar-keymap)
    (only (schemacs command) define-command current-prefix-arg uarg->integer)
    (only (schemacs core rx) rx-to-string)
    (only (schemacs core seq) seq-uniq)
    (only (schemacs data) string-to-number)
    (only (schemacs fns)
          concat %length %substring nth nreverse mapcar mapconcat identity sort
          string-lessp)
    (only (schemacs subr)
          string-greaterp replace-regexp-in-string split-string add-hook
          run-hooks)
    (only (schemacs casefiddle) downcase upcase capitalize)
    (only (schemacs character) char-to-string)
    (only (schemacs cmds) forward-char)
    (only (schemacs editfns)
          point point-min point-max goto-char char-after char-before
          insert delete-region save-excursion save-restriction
          narrow-to-region buffer-string buffer-substring-no-properties
          message eobp)
    (only (schemacs search)
          string-match looking-at match-string match-end replace-match)
    (only (schemacs buffer)
          current-buffer default-directory buffer-local-value
          set-buffer-local-value! with-current-buffer)
    (only (schemacs fileio)
          file-name-directory file-name-nondirectory
          file-name-as-directory directory-file-name expand-file-name file-exists-p
          file-directory-p file-regular-p file-symlink-p
          file-executable-p file-modes file-user-uid file-group-gid)
    (only (schemacs files) file-name-sans-extension file-name-extension
          file-truename)
    (only (schemacs diredc)
          file-attributes file-attribute-link-number file-attribute-user-id
          file-attribute-group-id file-attribute-size
          file-attribute-modes)
    (only (schemacs lread) read-from-string)
    (only (schemacs timefns) time-less-p time-equal-p)
    (only (schemacs calendar time-date) time-since)
    (only (schemacs ehelp) with-electric-help)
    (only (schemacs eshell esh-arg)
          eshell-parse-argument-hook *eshell-current-modifiers*
          eshell-arg-delimiter eshell-finish-arg)
    (only (schemacs eshell esh-util)
          eshell-stringify eshell-winnow-list eshell-find-delimiter
          eshell-user-id eshell-group-id eshell-file-attributes)
    (only (schemacs eshell esh-cmd) eshell-eval-argument)
    (only (schemacs eshell em-glob) *eshell-error-if-no-glob*))

  (export
   eshell-pred-load-hook *eshell-predicate-alist* *eshell-modifier-alist*
   eshell-predicate-help-string eshell-modifier-help-string
   eshell-pred-delimiter-pairs eshell-pred-mode-map eshell-pred-mode
   eshell-display-predicate-help eshell-display-modifier-help
   eshell-pred-initialize eshell-apply-modifiers eshell-parse-arg-modifier
   eshell-parse-modifiers eshell-add-pred-func
   eshell-get-comparison-modifier-argument
   eshell-get-numeric-modifier-argument
   eshell-get-delimited-modifier-argument eshell-pred-user-or-group
   eshell-pred-file-time eshell-pred-file-type eshell-pred-file-mode
   eshell-pred-file-links eshell-pred-file-size eshell-pred-substitute
   eshell-include-members eshell-join-members eshell-split-members)

  (begin

    (define (%nil? x) (or (not x) (null? x)))
    (define (%non-nil? x) (and x (not (null? x)) #t))
    (define (%listp x) (or (not x) (null? x) (pair? x)))

    (defgroup eshell-pred ()
      "This module allows for predicates to be applied to globbing
patterns (similar to zsh), in addition to string modifiers which can
be applied either to globbing results, variable references, or just
ordinary strings."
      :tag "Value modifiers and predicates"
      :group 'eshell-module)

    (define-custom eshell-pred-load-hook '()
      "A list of functions to run when `eshell-pred' is loaded."
      :version "24.1"                   ; removed eshell-pred-initialize
      :type 'hook
      :group 'eshell-pred)

    ;;----------------------------------------------------------------
    ;; User Variables (after their helper functions below, because the
    ;; alists' standards build thunks over them)
    ;;----------------------------------------------------------------

    (define eshell-predicate-help-string
      "Eshell predicate quick reference:

  -  follow symbolic references for predicates after the `-'
  ^  invert sense of predicates after the `^'

FILE TYPE:
  /  directories              s  sockets
  .  regular files            p  named pipes
  *  executable (files only)  @  symbolic links

  %x  file type == `x' (as by ls -l; so `c' = char device, etc.)

PERMISSION BITS (for owner/group/world):
  r/A/R  readable    s  setuid
  w/I/W  writable    S  setgid
  x/E/X  executable  t  sticky bit

OWNERSHIP:
  U               owned by effective uid
  G               owned by effective gid
  u(UID|\\='user\\=')   owned by UID/user
  g(GID|\\='group\\=')  owned by GID/group

FILE ATTRIBUTES:
  l[+-]N                 +/-/= N links
  a[Mwhms][+-](N|\\='FILE\\=') access time +/-/= N months/weeks/hours/mins/secs
			 (days if unspecified) if FILE specified,
			 use as comparison basis; so a+\\='file.c\\='
			 shows files accessed before file.c was
			 last accessed
  m[Mwhms][+-](N|\\='FILE\\=') modification time...
  c[Mwhms][+-](N|\\='FILE\\=') change time...
  L[kmp][+-]N            file size +/-/= N Kb/Mb/blocks

EXAMPLES:
  *(^@)         all non-dot files which are not symlinks
  .#*(^@)       all files which are not symbolic links
  **/.#*(*)     all executable files, searched recursively
  ***/*~f*(-/)  recursively (though not traversing symlinks),
		find all directories (or symlinks referring to
		directories) whose names do not begin with f.
  e*(*Lk+50)    executables 50k or larger beginning with `e'")

    (define eshell-modifier-help-string
      "Eshell modifier quick reference:

FOR SINGLE ARGUMENTS, or each argument of a list of strings:
  E  evaluate again
  L  lowercase
  U  uppercase
  C  capitalize
  h  dirname
  t  basename
  e  file extension
  r  strip file extension

  S       split string at any whitespace character
  S/PAT/  split string at each occurrence of PAT

FOR LISTS OF ARGUMENTS:
  o  sort alphabetically
  O  reverse sort alphabetically
  u  uniq list (typically used after :o or :O)
  R  reverse list

  j       join list members, separated by a space
  j/PAT/  join list members, separated by PAT
  i/PAT/  exclude all members not matching PAT
  x/PAT/  exclude all members matching PAT

  s/pat/match/   substitute PAT with MATCH
  gs/pat/match/  substitute PAT with MATCH for all occurrences

EXAMPLES:
  *.c(:o)  sorted list of .c files")

    (define eshell-pred-delimiter-pairs
      '((#\( . #\))
        (#\[ . #\])
        (#\< . #\>)
        (#\{ . #\})
        (#\' . #\')
        (#\" . #\")
        (#\/ . #\/)
        (#\| . #\|)))

    (defvar-keymap eshell-pred-mode-map
      "C-c M-q" 'eshell-display-predicate-help
      "C-c M-m" 'eshell-display-modifier-help)

    ;;----------------------------------------------------------------
    ;; Helper functions
    ;;----------------------------------------------------------------

    (define (%eshell-pred-read-datum)
      (let* ((start (point))
             (result (read-from-string
                      (buffer-substring-no-properties start (point-max)))))
        (goto-char (+ start (cdr result)))
        (car result)))

    (define (%eshell-pred-eval-function form)
      (cond
        ((procedure? form) form)
        ((and (pair? form) (eq? (car form) 'lambda))
         (guard (e (else #f)) (eval form (current-module))))
        (else
         (let ((v (guard (e (else #f)) (eval form (current-module)))))
           (and (procedure? v) v)))))

    (define (eshell-get-comparison-modifier-argument . rest)
      "Starting at point, get the comparison modifier argument, if any.
These are the -/+ characters, corresponding to `<' and `>',
respectively.  If no comparison modifier is at point, return `='.

FUNCTIONS, if non-nil, is a list of comparison functions,
specified as (LESS-THAN GREATER-THAN EQUAL-TO)."
      (let ((functions (or (and (pair? rest) (car rest))
                           (list < > =))))
        (if (memv (char-after) (list #\- #\+))
            (let ((c (char-after)))
              (let ((f (if (char=? c #\-)
                           (nth 0 functions)
                           (nth 1 functions))))
                (forward-char)
                f))
            (nth 2 functions))))

    (define (eshell-get-numeric-modifier-argument)
      "Starting at point, get the numeric modifier argument, if any.
If a number is found, update point to just after the number."
      (if (looking-at "[0-9]+")
          (let ((n (string-to-number (match-string 0))))
            (goto-char (match-end 0))
            n)
          #f))

    (define (eshell-get-delimited-modifier-argument . rest)
      "Starting at point, get the delimited modifier argument, if any.
If the character after point is a predicate/modifier
delimiter (see `eshell-pred-delimiter-pairs'), read the value of
the argument and update point to be just after the closing
delimiter.

If CHAINED-P is true, then another delimited modifier argument
will immediately follow this one.  In this case, when the opening
and closing delimiters are the same, update point to be just
before the closing delimiter.  This allows modifiers like
`:s/match/repl' to work as expected."
      (let* ((chained-p (and (pair? rest) (car rest)))
             (open (char-after))
             (pair (and open (assv open eshell-pred-delimiter-pairs)))
             (close (and pair (cdr pair)))
             (end (and pair (eshell-find-delimiter open close #f #f #t))))
        (if (not end)
            #f
            (let ((content
                   (replace-regexp-in-string
                    (rx-to-string `(seq "\\" (group (or "\\" ,open ,close))))
                    "\\1"
                    (buffer-substring-no-properties (+ 1 (point)) end))))
              (goto-char (if (and chained-p (char=? open close))
                             end
                             (+ 1 end)))
              content))))

    (define (eshell-pred-user-or-group mod-char mod-type attr-index get-id-func)
      "Return a predicate to test whether a file match a given user/group id."
      (let ((ugid (eshell-get-numeric-modifier-argument)))
        (if (not ugid)
            (let ((ugname (or (eshell-get-delimited-modifier-argument)
                              (error "Malformed ~a name string for modifier `~a'"
                                     mod-type mod-char))))
              (set! ugid (get-id-func ugname))))
        (if (not ugid)
            (error "Unknown ~a name specified for modifier `~a'"
                   mod-type mod-char))
        (lambda (file)
          (let* ((attrs (file-attributes file)))
            (if attrs
                (= (nth attr-index attrs) ugid)
                #f)))))

    (define (eshell-pred-file-time mod-char mod-type attr-index)
      "Return a predicate to test whether a file matches a certain time."
      (let* ((quantum 86400)
             (qual #f)
             (when #f)
             (first (char-after)))
        (if (memv first (list #\M #\w #\h #\m #\s))
            (begin
              (set! quantum first)
              (cond
                ((char=? quantum #\M) (set! quantum (* 60 60 24 30)))
                ((char=? quantum #\w) (set! quantum (* 60 60 24 7)))
                ((char=? quantum #\h) (set! quantum (* 60 60)))
                ((char=? quantum #\m) (set! quantum 60))
                ((char=? quantum #\s) (set! quantum 1)))
              (forward-char))
            #f)
        (set! qual (eshell-get-comparison-modifier-argument
                    (list time-less-p
                          (lambda (a b) (time-less-p b a))
                          time-equal-p)))
        (let ((number (eshell-get-numeric-modifier-argument)))
          (if number
              (set! when (time-since (* number quantum)))
              (let* ((file (or (eshell-get-delimited-modifier-argument)
                               (error "Malformed ~a time modifier `~a'"
                                      mod-type mod-char)))
                     (attrs (or (file-attributes file)
                                (error "Cannot stat file `~a'" file))))
                (set! when (nth attr-index attrs)))))
        (lambda (file)
          (let ((attrs (file-attributes file)))
            (if attrs
                (qual when (nth attr-index attrs))
                #f)))))

    (define (eshell-pred-file-type type)
      "Return a test which tests that the file is of a certain TYPE.
TYPE must be a character, and should be one of the possible options
that `ls -l' will show in the first column of its display."
      (when (char=? type #\%)
        (set! type (char-after))
        (if (memv type (list #\b #\c))
            (forward-char)
            (set! type #\%)))
      (let ((set (if (char=? type #\%)
                     (list #\b #\c)
                     (list type))))
        (lambda (file)
          (let ((attrs (eshell-file-attributes (directory-file-name file))))
            (if attrs
                (memv (string-ref (file-attribute-modes attrs) 0) set)
                #f)))))

    (define (eshell-pred-file-mode mode)
      "Return a test which tests that MODE pertains to the file."
      (lambda (file)
        (let ((modes (file-modes file 'nofollow)))
          (if modes
              (not (= (logand mode modes) 0))
              #f))))

    (define (eshell-pred-file-links)
      "Return a predicate to test whether a file has a given number of links."
      (let ((qual (eshell-get-comparison-modifier-argument))
            (amount (or (eshell-get-numeric-modifier-argument)
                        (error "Invalid file link count modifier `l'"))))
        (lambda (file)
          (let ((attrs (eshell-file-attributes file)))
            (if attrs
                (qual (file-attribute-link-number attrs) amount)
                #f)))))

    (define (eshell-pred-file-size)
      "Return a predicate to test whether a file is of a given size."
      (let ((quantum 1) (qual #f) (amount #f) (c (char-after)))
        (if (and c (memv (char-downcase c) (list #\k #\m #\p)))
            (begin
              (set! qual (char-downcase c))
              (cond
                ((char=? qual #\k) (set! quantum 1024))
                ((char=? qual #\m) (set! quantum (* 1024 1024)))
                ((char=? qual #\p) (set! quantum 512)))
              (forward-char)))
        (set! qual (eshell-get-comparison-modifier-argument))
        (set! amount
              (* (or (eshell-get-numeric-modifier-argument)
                     (error "Invalid file size modifier `L'"))
                 quantum))
        (lambda (file)
          (let ((attrs (eshell-file-attributes file)))
            (if attrs
                (qual (file-attribute-size attrs) amount)
                #f)))))

    (define (eshell-pred-substitute . rest)
      "Return a modifier function that will substitute matches."
      (let* ((repeat (and (pair? rest) (car rest)))
             (match (or (eshell-get-delimited-modifier-argument #t)
                        (error "Malformed pattern string for modifier `s'")))
             (replace (or (eshell-get-delimited-modifier-argument)
                          (error "Malformed replace string for modifier `s'")))
             (function (if repeat
                           (lambda (str)
                             (replace-regexp-in-string match replace str #t))
                           (lambda (str)
                             (if (string-match match str)
                                 (replace-match replace #t #f str)
                                 (error "~a: substitution failed" str))))))
        (lambda (lst) (mapcar function lst))))

    (define (eshell-include-members mod-char . rest)
      "Include only Lisp members matching a regexp.
If INVERT-P is non-nil, include only members not matching a regexp."
      (let* ((invert-p (and (pair? rest) (car rest)))
             (regexp (or (eshell-get-delimited-modifier-argument)
                         (error "Malformed pattern string for modifier `~a'"
                                mod-char)))
             (predicates
              (list (if invert-p
                        (lambda (elem) (not (string-match regexp elem)))
                        (lambda (elem) (string-match regexp elem))))))
        (lambda (lst)
          (eshell-winnow-list lst #f predicates))))

    (define (eshell-join-members)
      "Return a modifier function that join matches."
      (let ((str (or (eshell-get-delimited-modifier-argument)
                     " ")))
        (lambda (lst)
          (mapconcat identity lst str))))

    (define (eshell-split-members)
      "Return a modifier function that splits members."
      (let ((sep (eshell-get-delimited-modifier-argument)))
        (lambda (lst)
          (mapcar
           (lambda (str)
             (split-string str sep))
           lst))))

    (define (eshell-add-pred-func pred funcs negate follow)
      "Add the predicate function PRED to FUNCS."
      (when negate
        (let ((p pred))
          (set! pred (lambda (file) (not (p file))))))
      (when follow
        (let ((p pred))
          (set! pred (lambda (file) (p (file-truename file))))))
      (cons pred funcs))

    (define (eshell-apply-modifiers lst predicates modifiers string-desc)
      "Apply to list LST a series of PREDICATES and MODIFIERS.
STRING-DESC is the original string defining these predicates and
modifiers."
      (let ((stringified #f))
        (if (string? lst)
            (begin (set! lst (list lst)) (set! stringified #t)))
        (if (%listp lst)
            (begin
              (if (pair? lst)
                  (let ((filtered (eshell-winnow-list lst #f predicates)))
                    (set! lst
                          (if (pair? filtered)
                              filtered
                              (if (*eshell-error-if-no-glob*)
                                  (error "No matches found: (~a)"
                                         string-desc)
                                  filtered)))
                    #f))
              (while (pair? modifiers)
                (set! lst ((car modifiers) lst))
                (set! modifiers (cdr modifiers)))
              (if (and stringified (= (%length lst) 1))
                  (car lst)
                  lst))
            #f)))

    (define (eshell-parse-arg-modifier)
      "Parse a modifier that has been specified after an argument.
This function is specially for adding onto `eshell-parse-argument-hook'."
      (if (char=? (char-after) #\()
          (begin
            (forward-char)
            (let ((end (eshell-find-delimiter #\( #\))))
              (if (not end)
                  (throw 'eshell-incomplete "(")
                  (begin
                    (when (eshell-arg-delimiter (+ 1 end))
                      (save-restriction
                        (narrow-to-region (point) end)
                        (let* ((modifier-string (buffer-string))
                               (modifiers (eshell-parse-modifiers))
                               (preds (car modifiers))
                               (mods (cdr modifiers)))
                          (when (or preds mods)
                            ;; Has to go near the end (but before
                            ;; `eshell-splice-args'), which is only natural since
                            ;; syntactically it can only occur at the end.
                            (add-hook *eshell-current-modifiers*
                                      (lambda (lst)
                                        (eshell-apply-modifiers
                                         lst preds mods modifier-string))
                                      90)))))
                    (goto-char (+ 1 end))
                    (eshell-finish-arg)))))
          #f))

    (define (eshell-parse-modifiers)
      "Parse value modifiers and predicates at point.
Return a cons cell of the form

  (PRED-FUNC-LIST . MOD-FUNC-LIST)

PRED-FUNC-LIST is a list of predicate functions.  MOD-FUNC-LIST
is a list of result modifier functions.  PRED-FUNCS take a
filename and return t if the test succeeds; MOD-FUNCS take any
list of strings and perform a modification, returning the
resultant list of strings."
      (let ((negate #f) (follow #f) (preds '()) (mods '()))
        (guard (e ((and (error-object? e)
                        (string=? (error-object-message e) "End of buffer"))
                   (error "Predicate or modifier ended prematurely"))
                  (else (raise e)))
          (while (not (eobp))
            (let ((ch (char-after)))
              (cond
                ((char=? ch #\')
                 (forward-char)
                 (if (looking-at "[^|':]")
                     (let ((func (%eshell-pred-read-datum)))
                       (let ((fn (%eshell-pred-eval-function func)))
                         (if fn
                             (set! preds
                                   (eshell-add-pred-func fn preds
                                                         negate follow))
                             (error "Invalid function predicate `~a'"
                                    (eshell-stringify func)))))
                     (error "Invalid function predicate")))
                ((char=? ch #\^)
                 (forward-char)
                 (set! negate (not negate)))
                ((char=? ch #\-)
                 (forward-char)
                 (set! follow (not follow)))
                ((char=? ch #\|)
                 (forward-char)
                 (if (looking-at "[^|':]")
                     (let ((func (%eshell-pred-read-datum)))
                       (let ((fn (%eshell-pred-eval-function func)))
                         (if fn
                             (set! mods
                                   (cons (lambda (lst) (mapcar fn lst))
                                         mods))
                             (error "Invalid function modifier `~a'"
                                    (eshell-stringify func)))))
                     (error "Invalid function modifier")))
                ((char=? ch #\:)
                 (forward-char)
                 (let ((mod (assv (char-after) (*eshell-modifier-alist*))))
                   (if (not mod)
                       (error "Unknown modifier character `~a'" (char-after))
                       (begin
                         (forward-char)
                         (set! mods (cons ((cdr mod)) mods))))))
                (else
                 (let ((pred (assv ch (*eshell-predicate-alist*))))
                   (if (not pred)
                       (error "Unknown predicate character `~a'" ch)
                       (begin
                         (forward-char)
                         (set! preds
                               (eshell-add-pred-func ((cdr pred)) preds
                                                     negate follow))))))))))
        (cons (nreverse preds) (nreverse mods))))

    (define-command (eshell-display-predicate-help)
      (interactive)
      (with-electric-help
       (lambda ()
         (insert eshell-predicate-help-string))))

    (define-command (eshell-display-modifier-help)
      (interactive)
      (with-electric-help
       (lambda ()
         (insert eshell-modifier-help-string))))

    (define-minor-mode eshell-pred-mode
      "Minor mode for the eshell-pred module.

\\{eshell-pred-mode-map}"
      :keymap eshell-pred-mode-map)

    (define (eshell-pred-initialize)    ;Called from `eshell-mode' via intern-soft!
      "Initialize the predicate/modifier code."
      ;; Make sure this function runs before `eshell-parse-glob-chars'.
      (add-hook eshell-parse-argument-hook eshell-parse-arg-modifier 50 #t)
      (eshell-pred-mode))

    (define-custom *eshell-predicate-alist*
      (list
       (cons #\/ (lambda () (eshell-pred-file-type #\d)))   ; directories
       (cons #\. (lambda () (eshell-pred-file-type #\-)))   ; regular files
       (cons #\= (lambda () (eshell-pred-file-type #\s)))   ; sockets
       (cons #\p (lambda () (eshell-pred-file-type #\p)))   ; named pipes
       (cons #\@ (lambda () (eshell-pred-file-type #\l)))   ; symbolic links
       (cons #\% (lambda () (eshell-pred-file-type #\%)))   ; user-specified
       (cons #\r (lambda () (eshell-pred-file-mode #o0400))) ; owner-readable
       (cons #\w (lambda () (eshell-pred-file-mode #o0200))) ; owner-writable
       (cons #\x (lambda () (eshell-pred-file-mode #o0100))) ; owner-executable
       (cons #\A (lambda () (eshell-pred-file-mode #o0040))) ; group-readable
       (cons #\I (lambda () (eshell-pred-file-mode #o0020))) ; group-writable
       (cons #\E (lambda () (eshell-pred-file-mode #o0010))) ; group-executable
       (cons #\R (lambda () (eshell-pred-file-mode #o0004))) ; world-readable
       (cons #\W (lambda () (eshell-pred-file-mode #o0002))) ; world-writable
       (cons #\X (lambda () (eshell-pred-file-mode #o0001))) ; world-executable
       (cons #\s (lambda () (eshell-pred-file-mode #o4000))) ; setuid
       (cons #\S (lambda () (eshell-pred-file-mode #o2000))) ; setgid
       (cons #\t (lambda () (eshell-pred-file-mode #o1000))) ; sticky bit
       (cons #\U (lambda ()
                   (lambda (file)
                     (if (file-exists-p file)
                         (= (file-attribute-user-id (file-attributes file))
                            (file-user-uid))))))
       (cons #\G (lambda ()
                   (lambda (file)
                     (if (file-exists-p file)
                         (= (file-attribute-group-id (file-attributes file))
                            (file-group-gid))))))
       (cons #\* (lambda ()
                   (lambda (file)
                     (and (file-regular-p file)
                          (not (file-symlink-p file))
                          (file-executable-p file)))))
       (cons #\l (lambda () (eshell-pred-file-links)))
       (cons #\u (lambda ()
                   (eshell-pred-user-or-group #\u "user" 2 eshell-user-id)))
       (cons #\g (lambda ()
                   (eshell-pred-user-or-group #\g "group" 3 eshell-group-id)))
       (cons #\a (lambda () (eshell-pred-file-time #\a "access" 4)))
       (cons #\m (lambda () (eshell-pred-file-time #\m "modification" 5)))
       (cons #\c (lambda () (eshell-pred-file-time #\c "change" 6)))
       (cons #\L (lambda () (eshell-pred-file-size))))
      "A list of predicates than can be applied to a globbing pattern.
The format of each entry is

  (CHAR . PREDICATE-FUNC-SEXP)"
      :type '(repeat (cons character sexp))
      :risky #t
      :group 'eshell-pred)

    (define-custom *eshell-modifier-alist*
      (list
       (cons #\E (lambda () (lambda (lst) (mapcar eshell-eval-argument lst))))
       (cons #\L (lambda () (lambda (lst) (mapcar downcase lst))))
       (cons #\U (lambda () (lambda (lst) (mapcar upcase lst))))
       (cons #\C (lambda () (lambda (lst) (mapcar capitalize lst))))
       (cons #\h (lambda () (lambda (lst) (mapcar file-name-directory lst))))
       (cons #\i (lambda () (eshell-include-members #\i)))
       (cons #\x (lambda () (eshell-include-members #\x #t)))
       (cons #\r (lambda ()
                   (lambda (lst) (mapcar file-name-sans-extension lst))))
       (cons #\e (lambda () (lambda (lst) (mapcar file-name-extension lst))))
       (cons #\t (lambda ()
                   (lambda (lst) (mapcar file-name-nondirectory lst))))
       (cons #\q (lambda () identity))    ; Obsolete as of Emacs 31.1.
       (cons #\u (lambda () seq-uniq))
       (cons #\o (lambda () (lambda (lst) (sort lst string-lessp))))
       (cons #\O (lambda () (lambda (lst) (sort lst string-greaterp))))
       (cons #\j (lambda () (eshell-join-members)))
       (cons #\S (lambda () (eshell-split-members)))
       (cons #\R (lambda () reverse))
       (cons #\g (lambda ()
                   (forward-char)
                   (if (char=? (char-before) #\s)
                       (eshell-pred-substitute #t)
                       (error "`g' modifier cannot be used alone"))))
       (cons #\s (lambda () (eshell-pred-substitute))))
      "A list of modifiers than can be applied to an argument expansion.
The format of each entry is

  (CHAR . MODIFIER-FUNC-SEXP)"
      :type '(repeat (cons character sexp))
      :risky #t
      :group 'eshell-pred)))
