(define-library (schemacs thingatpt)
  ;; GNU Emacs's `lisp/thingatpt.el': "get the `thing' at point".
  ;;
  ;; Departures from the C, and why:
  ;;
  ;;   * **The three provider alists are parameters with a buffer-local
  ;;     half**, because Emacs `defvar`s them and modes `setq-local` an
  ;;     append. The tree's accessor pair (`*x*` as the global, the
  ;;     buffer slot over it) is the shape `paragraph-start` has.
  ;;
  ;;   * **`forward-thing`'s `intern-soft` + `functionp` fallback is a
  ;;     registry.** Emacs builds `(intern (format "forward-%s" thing))`
  ;;     and tests it with `functionp`, which is an obarray lookup; this
  ;;     tree has neither an obarray nor a function table, so
  ;;     `%forward-thing-movers` lists the movers Emacs's own documented
  ;;     things reach (`forward-word`, `forward-line`, ...), filled at the
  ;;     end of this library. A new thing that is available only as a
  ;;     `forward-X` needs an entry there, or `(put 'X 'forward-op PROC)`,
  ;;     which both Emacsen honour.
  ;;
  ;;   * **`thing-at-point-newsgroup-p` has no Gnus arm.** The C reads
  ;;     `gnus-active-hashtb` and friends with `symbol-value` and tests
  ;;     them with `obarrayp`/`gethash`; neither exists here, and this
  ;;     tree has no Gnus, so the path an Emacs with Gnus *unloaded*
  ;;     takes is what this does - it falls back to
  ;;     `thing-at-point-newsgroup-heads`.
  ;;
  ;;   * **`thing-at-point--read-from-whole-string` reads with this
  ;;     tree's reader** (`lread.scm`'s `read-from-string`), the same
  ;;     departure `eval-expression` carries. Its `end-of-file` test is
  ;;     a message match, because the tree has one error type.
  ;;
  ;;   * `thing-at-point--end-of-sexp`'s `(eq char-syntax ?\))` compares
  ;;     a *syntax descriptor* (a cons) with a character and is therefore
  ;;     never true - in GNU Emacs 31.1 too, measured: `(syntax-after
  ;;     POS)` is `(5 . 40)`, `(eq ... ?\))` is nil. The port keeps the
  ;;     comparison as Emacs wrote it; do not "fix" it without checking
  ;;     the C again.
  ;;
  ;; The rest is Emacs's, including the URL machinery (whose regexps
  ;; and heuristics are copied), the `define-thing-chars` macro (a
  ;; `syntax-case` macro here, as `put` holds the lambdas), and the
  ;; property-based things.
  ;;------------------------------------------------------------

  (import
    (scheme base)
    (scheme char)
    (only (guile) syntax-case syntax quasisyntax unsyntax datum->syntax
          syntax->datum with-syntax throw catch)
    (only (schemacs symbol-props) get put)
    (only (schemacs buffer) buffer-local-value set-buffer-local-value!
          current-buffer *case-fold-search*)
    (only (schemacs editfns)
          point point-min point-max goto-char save-excursion
          buffer-substring buffer-substring-no-properties
          char-after char-before bolp eobp
          line-beginning-position line-end-position forward-line
          region-beginning region-end save-restriction narrow-to-region)
    (only (schemacs syntax)
          char-syntax syntax-after syntax-ppss
          parse-partial-sexp scan-lists skip-syntax-backward
          skip-chars-forward skip-chars-backward
          forward-word scan-error?
          *parse-sexp-ignore-comments*)
    (only (schemacs search)
          re-search-forward re-search-backward match-beginning match-end
          string-match)
    (only (schemacs core regexp-opt) regexp-opt)
    (only (schemacs fns) string-search concat nth)
    (only (schemacs data) sequencep stringp string-to-number listp /=)
    (only (schemacs subr) ignore-errors error-message-string intern intern-soft
          string-prefix-p ignore car-safe
          forward-symbol forward-whitespace)
    (only (schemacs core byte-run)
          make-obsolete define-obsolete-function-alias)
    (only (schemacs fileio) expand-file-name file-exists-p)
    (only (schemacs faces) facep)
    (only (schemacs simple) use-region-p)
    (only (schemacs mouse) mouse-set-point)
    (only (schemacs textprop)
          set-text-properties get-char-property
          next-single-char-property-change
          previous-single-char-property-change)
    (only (schemacs core text-property-search)
          text-property-search-forward text-property-search-backward
          prop-match-beginning prop-match-end)
    (only (schemacs paren) blink-matching-check-mismatch)
    (only (schemacs core lisp)
          forward-sexp forward-list up-list beginning-of-defun end-of-defun)
    (only (schemacs cmds) forward-char beginning-of-line)
    (only (schemacs core shorthands) shorthands-intern)
    ;; `read-library-name`'s default guess is asked through files.scm's
    ;; seam; see the install at the end of this library.
    (only (schemacs files) *thing-at-point-function*)
    (only (schemacs lread) read-from-string)
    (only (schemacs core rx) rx)
    (only (schemacs core seq) seq-some seq-reduce)
    (only (schemacs textmodes paragraphs) forward-sentence)
    (only (schemacs pages) forward-page))

  (export thing-at-point-provider-alist set!thing-at-point-provider-alist
          forward-thing-provider-alist set!forward-thing-provider-alist
          bounds-of-thing-at-point-provider-alist
          set!bounds-of-thing-at-point-provider-alist
          forward-thing bounds-of-thing-at-point thing-at-point
          bounds-of-thing-at-mouse thing-at-mouse
          beginning-of-thing end-of-thing
          in-string-p
          end-of-sexp beginning-of-sexp
          define-thing-chars
          thing-at-point-file-name-chars
          thing-at-point-file-at-point thing-at-point-face-at-point
          thing-at-point-looking-at
          thing-at-point-url-at-point thing-at-point-bounds-of-url-at-point
          thing-at-point-newsgroup-p
          word-at-point sentence-at-point
          thing-at-point--read-from-whole-string read-from-whole-string
          form-at-point sexp-at-point symbol-at-point number-at-point
          list-at-point
          thing-at-point-for-char-property
          forward-thing-for-char-property
          bounds-of-thing-at-point-for-char-property)

  (begin

    ;;----------------------------------------------------------------
    ;; Providers (`thingatpt.el:57'-`:98')
    ;;------------------------------------------------------------------

    (define *thing-at-point-provider-alist* (make-parameter '()))

    (define (thing-at-point-provider-alist)
      "Alist of providers for returning a \"thing\" at point.
This variable can be set globally, or appended to buffer-locally
by modes, to provide functions that will return a \"thing\" at
point.  The first provider for the \"thing\" that returns a
non-nil value wins."
      (let ((buffer (current-buffer)))
        (if buffer
            (buffer-local-value buffer 'thing-at-point-provider-alist
                                (*thing-at-point-provider-alist*))
            (*thing-at-point-provider-alist*))))

    (define (set!thing-at-point-provider-alist value)
      (set-buffer-local-value! (current-buffer)
                               'thing-at-point-provider-alist value))

    (define *forward-thing-provider-alist* (make-parameter '()))

    (define (forward-thing-provider-alist)
      "Alist of providers for moving forward to the end of the next \"thing\".
Each function should take a single argument BACKWARD, which is
non-nil if the function should instead move to the beginning of
the previous thing.  The provider for \"thing\" that moves point
by the smallest non-zero distance wins."
      (let ((buffer (current-buffer)))
        (if buffer
            (buffer-local-value buffer 'forward-thing-provider-alist
                                (*forward-thing-provider-alist*))
            (*forward-thing-provider-alist*))))

    (define (set!forward-thing-provider-alist value)
      (set-buffer-local-value! (current-buffer)
                               'forward-thing-provider-alist value))

    (define *bounds-of-thing-at-point-provider-alist*
      (make-parameter '()))

    (define (bounds-of-thing-at-point-provider-alist)
      "Alist of providers to return the bounds of a \"thing\" at point.
The first provider for the \"thing\" that returns a non-nil value
wins."
      (let ((buffer (current-buffer)))
        (if buffer
            (buffer-local-value buffer
                                'bounds-of-thing-at-point-provider-alist
                                (*bounds-of-thing-at-point-provider-alist*))
            (*bounds-of-thing-at-point-provider-alist*))))

    (define (set!bounds-of-thing-at-point-provider-alist value)
      (set-buffer-local-value! (current-buffer)
                               'bounds-of-thing-at-point-provider-alist value))

    ;;----------------------------------------------------------------
    ;; Basic movement (`:103')
    ;;------------------------------------------------------------------

    (define %forward-thing-movers '())
    ;; ^ The obarray stand-in: `(THING . PROCEDURE)` for every
    ;; `forward-THING` Emacs's default resolution reaches. Filled at the
    ;; end of the library, once the procedures it names exist.

    (define (%forward-op thing)
      ;; Emacs: `(or (get thing 'forward-op)
      ;;              (intern-soft (format "forward-%s" thing)))`, then
      ;; `functionp`. A property value may be a procedure here, or a
      ;; symbol this library can resolve through the registry.
      ;;--------------------------------------------------------------
      (let ((value (get thing 'forward-op)))
        (cond ((procedure? value) value)
              ((symbol? value)
               (let ((entry (assq value %forward-thing-movers)))
                 (and entry (cdr entry))))
              (else
               (let ((entry (assq thing %forward-thing-movers)))
                 (and entry (cdr entry)))))))

    (define (forward-thing thing . rest)
      "Move forward to the end of the Nth next THING.
THING should be a symbol specifying a type of syntactic entity.
Possibilities include `symbol', `list', `sexp', `defun', `number',
`filename', `url', `email', `uuid', `word', `sentence', `whitespace',
`line', and `page'."
      (let ((n (or (and (pair? rest) (car rest)) 1)))
        (if (assq thing (forward-thing-provider-alist))
            (let* ((backward (< n 0))
                   (reducer (if backward max min))
                   (limit (if backward (point-min) (point-max))))
              (catch 'done
                (lambda ()
                  (let loop ((left (abs n)))
                    (if (> left 0)
                        (let ((new-point
                               (seq-reduce
                                (lambda (value elt)
                                  (if (eq? (car elt) thing)
                                      (save-excursion
                                        ((cdr elt) backward)
                                        (if value
                                            (reducer value (point))
                                            (point)))
                                      value))
                                (forward-thing-provider-alist) #f)))
                          (if (and new-point (/= new-point (point)))
                              (begin (goto-char new-point)
                                     (loop (- left 1)))
                              ;; If we didn't move point, move to our
                              ;; limit (min or max point), and
                              ;; terminate.
                              (begin (goto-char limit)
                                     (throw 'done #t))))
                        #f)))
                  ;; Guile's `catch` wants a handler; the C's
                  ;; `(catch 'done ...)` answers the thrown value.
                  (lambda (key . args)
                    (if (pair? args) (car args) #f))))
            (let ((forward-op (%forward-op thing)))
              (if (procedure? forward-op)
                  (forward-op n)
                  (error "Can't determine how to move over a ~a" thing))))))

    ;;----------------------------------------------------------------
    ;; `bounds-of-thing-at-point' (`:143')
    ;;------------------------------------------------------------------

    (define (%thing-nonnil value)
      ;; Elisp's nil test on a provider's or property's value: `'()` is
      ;; true in Scheme.
      ;;--------------------------------------------------------------
      (and value (not (null? value)) value))

    (define (bounds-of-thing-at-point thing)
      "Determine the start and end buffer locations for the THING at point.
Return a cons cell (START . END) giving the start and end
positions of the thing found."
      (cond
       ((seq-some (lambda (elt)
                    (and (eq? (car elt) thing)
                         (%thing-nonnil ((cdr elt)))))
                  (bounds-of-thing-at-point-provider-alist)))
       ((get thing 'bounds-of-thing-at-point)
        (%thing-nonnil ((get thing 'bounds-of-thing-at-point))))
       ;; If the buffer is totally empty, give up.
       ((and (not (eq? thing 'whitespace))
             (save-excursion
               (goto-char (point-min))
               (not (re-search-forward "[^\t\n ]" #f #t))))
        #f)
       ;; Find the thing.
       (else
        (let ((orig (point)))
          (ignore-errors
            (save-excursion
              ;; Try moving forward, then back.
              ((or (get thing 'end-op)
                   (lambda () (forward-thing thing 1))))
              ((or (get thing 'beginning-op)
                   (lambda () (forward-thing thing -1))))
              (let ((beg (point)))
                (if (<= beg orig)
                    ;; If that brings us all the way back to ORIG, it
                    ;; worked.  But END may not be the real end.  So find
                    ;; the real end that corresponds to BEG.
                    (let ((real-end
                           (begin
                             ((or (get thing 'end-op)
                                  (lambda () (forward-thing thing 1))))
                             (point))))
                      (if (and (<= orig real-end) (< beg real-end))
                          (cons beg real-end)
                          #f))
                    ;; Try a second time, moving backward first and then
                    ;; forward, so that we can find a thing that ends at
                    ;; ORIG. Emacs's `if' has several else forms here;
                    ;; Scheme needs the `begin'.
                    (begin
                      (goto-char orig)
                      ((or (get thing 'beginning-op)
                           (lambda () (forward-thing thing -1))))
                      ((or (get thing 'end-op)
                           (lambda () (forward-thing thing 1))))
                      (let ((end (point))
                            (real-beg
                             (begin
                               ((or (get thing 'beginning-op)
                                    (lambda () (forward-thing thing -1))))
                               (point))))
                        (if (and (<= real-beg orig) (<= orig end)
                                 (< real-beg end))
                            (cons real-beg end)
                            #f)))))))))))

    (define (thing-at-point thing . rest)
      "Return the THING at point.
When the optional argument NO-PROPERTIES is non-nil,
strip text properties from the return value."
      (let ((no-properties (and (pair? rest) (car rest))))
        (let ((text
               (cond
                ((let loop ((alist (thing-at-point-provider-alist)))
                   (if (or (not alist) (null? alist))
                       #f
                       (let ((elt (car alist)))
                         (let ((result (and (eq? (car elt) thing)
                                            ((cdr elt)))))
                           (if (%thing-nonnil result)
                               result
                               (loop (cdr alist))))))))
                ((get thing 'thing-at-point)
                 (%thing-nonnil ((get thing 'thing-at-point))))
                (else
                 (let ((bounds (bounds-of-thing-at-point thing)))
                   (if bounds
                       (buffer-substring (car bounds) (cdr bounds))
                       #f))))))
          (when (and text no-properties (sequencep text))
            ;; The C's `(set-text-properties 0 (length text) nil text)':
            ;; a string has properties to strip, a provider that answers
            ;; a list has none.
            (when (string? text)
              (set-text-properties 0 (string-length text) #f text)))
          text)))
  

    ;;----------------------------------------------------------------
    ;; Mouse (`:247')
    ;;------------------------------------------------------------------

    (define (bounds-of-thing-at-mouse event thing)
      "Determine start and end locations for THING at mouse click given by EVENT.
Like `bounds-of-thing-at-point', but tries to use the position in EVENT
where the mouse button is clicked to find the thing nearby."
      (save-excursion
        (mouse-set-point event)
        (bounds-of-thing-at-point thing)))

    (define (thing-at-mouse event thing . rest)
      "Return the THING at mouse click specified by EVENT.
Like `thing-at-point', but tries to use the position in EVENT
where the mouse button is clicked to find the thing nearby."
      (save-excursion
        (mouse-set-point event)
        (apply thing-at-point thing rest)))

    ;;----------------------------------------------------------------
    ;; Go to beginning/end (`:266')
    ;;------------------------------------------------------------------

    (define (beginning-of-thing thing)
      "Move point to the beginning of THING.
The bounds of THING are determined by `bounds-of-thing-at-point'."
      (let ((bounds (bounds-of-thing-at-point thing)))
        (or bounds (error "No ~a here" thing))
        (goto-char (car bounds))))

    (define (end-of-thing thing)
      "Move point to the end of THING.
The bounds of THING are determined by `bounds-of-thing-at-point'."
      (let ((bounds (bounds-of-thing-at-point thing)))
        (or bounds (error "No ~a here" thing))
        (goto-char (cdr bounds))))

    ;;----------------------------------------------------------------
    ;; Special cases (`:280')
    ;;------------------------------------------------------------------

    ;; Lines
    ;; bolp will be false when you click on the last line in the buffer
    ;; and it has no final newline.
    (put 'line 'beginning-op
         (lambda ()
           (if (bolp)
               (forward-line -1)
               (beginning-of-line))))

    ;; Strings

    (define (thing-at-point-bounds-of-string-at-point)
      "Return the bounds of the string at point.
Prefer the enclosing string with fallback on sexp at point.
\\[Internal function used by `bounds-of-thing-at-point'.]"
      (save-excursion
        (let ((ppss (syntax-ppss)))
          (if (nth 3 ppss)
              ;; Inside the string
              (ignore-errors
                (goto-char (nth 8 ppss))
                (cons (point) (begin (forward-sexp) (point))))
              ;; At the beginning of the string
              (let ((ca (char-after)))
                (if (and ca (char=? (char-syntax ca) #\"))
                    (let ((bound (bounds-of-thing-at-point 'sexp)))
                      (and bound
                           (<= (car bound) (point)) (< (point) (cdr bound))
                           bound))
                    #f))))))

    (put 'string 'bounds-of-thing-at-point
         thing-at-point-bounds-of-string-at-point)

    (define (in-string-p)
      "Return non-nil if point is in a string."
      (let ((orig (point)))
        (save-excursion
          (beginning-of-defun)
          (nth 3 (parse-partial-sexp (point) orig)))))

    (make-obsolete 'in-string-p 'syntax-ppss "25.1")

    ;; Sexps

    (define (thing-at-point--end-of-sexp)
      "Move point to the end of the current sexp."
      (let ((syntax (syntax-after (point))))
        ;; The comparison is Emacs's and never holds (`syntax-after`
        ;; answers a descriptor cons); see the header.
        (if (or (eq? syntax #\))
                (and (eq? syntax #\") (nth 3 (syntax-ppss))))
            (forward-char 1)
            (guard (e ((scan-error? e) #f))
              (forward-sexp 1)))))

    (put 'sexp 'end-op thing-at-point--end-of-sexp)

    (define (thing-at-point--beginning-of-sexp)
      "Move point to the beginning of the current sexp."
      (let ((syntax (char-syntax (char-before))))
        (if (or (eq? syntax #\()
                (and (eq? syntax #\") (nth 3 (syntax-ppss))))
            (forward-char -1)
            (forward-sexp -1))))

    (put 'sexp 'beginning-op thing-at-point--beginning-of-sexp)

    ;; Symbols

    (define (thing-at-point--beginning-of-symbol)
      "Move point to the beginning of the current symbol."
      (and (re-search-backward "\\(\\sw\\|\\s_\\)+")
           (skip-syntax-backward "w_")))

    (put 'symbol 'beginning-op thing-at-point--beginning-of-symbol)

    ;; Lists

    (define (thing-at-point-bounds-of-list-at-point)
      "Return the bounds of the list at point.
Prefer the enclosing list with fallback on sexp at point.
\\[Internal function used by `bounds-of-thing-at-point'.]"
      (save-excursion
        (if (ignore-errors (up-list -1))
            (ignore-errors (cons (point) (begin (forward-sexp) (point))))
            (let ((bound (bounds-of-thing-at-point 'sexp)))
              (and bound
                   (<= (car bound) (point)) (< (point) (cdr bound))
                   bound)))))

    (put 'list 'bounds-of-thing-at-point
         thing-at-point-bounds-of-list-at-point)

    ;; Defuns

    (put 'defun 'beginning-op beginning-of-defun)
    (put 'defun 'end-op       end-of-defun)
    (put 'defun 'forward-op   end-of-defun)

    ;;----------------------------------------------------------------
    ;; Things defined by sets of characters (`:386')
    ;;------------------------------------------------------------------

    (define-syntax define-thing-chars
      (lambda (stx)
        ;; Emacs's macro puts lambdas on THING's properties; the quoted
        ;; THING is built with the call site's context so the `put` is
        ;; this library's procedure and the lambda body's names resolve
        ;; here too.
        (syntax-case stx ()
          ((_ thing chars)
           ;; The quoted THING is built as a syntax object and spliced
           ;; through an ordinary transformer variable: a `with-syntax`
           ;; pattern variable cannot be unsyntaxed ("reference to
           ;; pattern variable outside syntax form", measured).
           (let ((quoted (datum->syntax
                          stx (list 'quote (syntax->datum (syntax thing))))))
             #`(begin
                 (put #,quoted 'end-op
                      (lambda ()
                        (re-search-forward (concat "\\=[" chars "]*")
                                           #f #t)))
                 (put #,quoted 'beginning-op
                      (lambda ()
                        (if (re-search-backward (concat "[^" chars "]")
                                                #f #t)
                            (forward-char)
                            (goto-char (point-min)))))))))))

    ;; Filenames

        ;  Characters allowable in filenames.
(define thing-at-point-file-name-chars "-@~/[:alnum:]_.${}#%,:")

    (define-thing-chars filename thing-at-point-file-name-chars)

    ;; Files

    (define (thing-at-point-file-at-point . ignored)
      "Return the name of the existing file at point."
      (let ((filename (thing-at-point 'filename)))
        (if filename
            (begin
              (set! filename (expand-file-name filename))
              (and (file-exists-p filename) filename))
            #f)))

    (put 'existing-filename 'bounds-of-thing-at-point
         (lambda ()
           (and (thing-at-point 'existing-filename)
                (bounds-of-thing-at-point 'filename))))
    (put 'existing-filename 'thing-at-point thing-at-point-file-at-point)

    ;; Faces

    (define (thing-at-point-face-at-point . ignored)
      "Return the name of the face at point as a symbol."
      (let ((face (thing-at-point 'symbol)))
        (if face
            (and (facep face) (intern face))
            #f)))

    (put 'face 'thing-at-point thing-at-point-face-at-point)

    ;;----------------------------------------------------------------
    ;; URIs (`:433')
    ;;------------------------------------------------------------------

        ;  Regexp matching the beginning of a well-formed URI.
    ;  If nil, construct the regexp from `thing-at-point-uri-schemes'.
(define thing-at-point-beginning-of-url-regexp #f)

        ;  Regexp matching the host and filename or e-mail part of a URL.
(define thing-at-point-url-path-regexp
      "[^]\t\n \"'<>[^`{}]*[^]\t\n \"'<>[^`{}.,;]+")

        ;  Regexp matching a URI without a scheme component.
(define thing-at-point-short-url-regexp
      (string-append "[-A-Za-z0-9]+\\.[-A-Za-z0-9.]+"
                     thing-at-point-url-path-regexp))

        ;  List of URI schemes recognized by `thing-at-point-url-at-point'.
(define thing-at-point-uri-schemes
      ;; Officials from https://www.iana.org/assignments/uri-schemes.html
      '("aaa://" "about:" "acap://" "apt:" "bzr://" "bzr+ssh://"
        "attachment:/" "chrome://" "cid:" "content://" "crid://" "cvs://"
        "data:" "dav:" "dict://" "doi:" "dns:" "dtn:" "feed:" "file:/"
        "finger://" "fish://" "ftp://" "geo:" "git://" "go:" "gopher://"
        "h323:" "http://" "https://" "im:" "imap://" "info:" "ipp:"
        "irc://" "irc6://" "ircs://" "iris.beep:" "jar:" "ldap://"
        "ldaps://" "magnet:" "mailto:" "mid:"  "mtqp://" "mupdate://"
        "news:" "nfs://" "nntp://" "opaquelocktoken:" "pop://" "pres:"
        "resource://" "rmi://" "rsync://" "rtsp://" "rtspu://" "service:"
        "sftp://" "sip:" "sips:" "smb://" "sms:" "snmp://" "soap.beep://"
        "soap.beeps://" "ssh://" "svn://" "svn+ssh://" "tag:" "tel:"
        "telnet://" "tftp://" "tip://" "tn3270://" "udp://" "urn:"
        "uuid:" "vemmi://"  "webcal://" "xri://" "xmlrpc.beep://"
        "xmlrpc.beeps://" "z39.50r://" "z39.50s://" "xmpp:"
        ;; Unofficial
        "gemini://"
        ;; Compatibility
        "fax:" "man:" "mms://" "mmsh://" "modem:" "prospero:" "snews:"
        "wais://"))

        ;  Regexp matching a URL marked up per RFC1738.
(define thing-at-point-markedup-url-regexp "<URL:\\([^<>\n]+\\)>")

        ;  Regexp matching a newsgroup name.
(define thing-at-point-newsgroup-regexp
      "\\`[[:lower:]]+\\.[-+[:lower:]_0-9.]+\\'")

        ;  Used by `thing-at-point-newsgroup-p' if gnus is not running.
(define thing-at-point-newsgroup-heads
      '("alt" "comp" "gnu" "misc" "news" "sci" "soc" "talk"))

        ;  Default scheme for ill-formed URIs that look like <foo@example.com>.
    ;  If nil, do not give such URIs a scheme.
(define thing-at-point-default-mail-uri-scheme "mailto")

    (define (thing-at-point-bounds-of-url-at-point . rest)
      "Return a cons cell containing the start and end of the URI at point.
Try to find a URI using `thing-at-point-markedup-url-regexp'.
If that fails, try with `thing-at-point-beginning-of-url-regexp'.
If that also fails, and optional argument LAX is non-nil, return
the bounds of a possible ill-formed URI (one lacking a scheme)."
      (let ((lax (and (pair? rest) (car rest))))
        (or (thing-at-point--bounds-of-markedup-url)
            ;; Otherwise, find the bounds within which a URI may
            ;; exist.  The method is similar to `ffap-string-at-point'.
            ;; Note that URIs may contain parentheses but may not
            ;; contain spaces (RFC3986).
            (let* ((allowed-chars "--:=&?$+@-Z_[:alpha:]~#,%;*()!'[]")
                   (skip-before "^[0-9a-zA-Z]")
                   (skip-after ":;.,!?'")
                   (pt (point))
                   (beg (save-excursion
                          (skip-chars-backward allowed-chars)
                          (skip-chars-forward skip-before pt)
                          (point)))
                   (end (save-excursion
                          (skip-chars-forward allowed-chars)
                          (skip-chars-backward skip-after pt)
                          (point))))
              (or (thing-at-point--bounds-of-well-formed-url beg end pt)
                  (if lax (cons beg end) #f))))))

    (put 'url 'bounds-of-thing-at-point
         thing-at-point-bounds-of-url-at-point)

    (define (thing-at-point--bounds-of-markedup-url)
      (if thing-at-point-markedup-url-regexp
        (parameterize ((*case-fold-search* #t))
          (let ((pt (point))
                (beg (line-beginning-position))
                (end (line-end-position))
                (found #f))
            (save-excursion
              (goto-char beg)
              (let loop ()
                ;; Emacs's `while` guard; the body's `and` moves point to
                ;; END when its search fails, which ends the loop.
                (when (and (not found) (<= (point) pt) (< (point) end))
                  (when (and (re-search-forward
                              thing-at-point-markedup-url-regexp end 1)
                             (> (point) pt))
                    (set! found #t))
                  (loop))))
            (if found
                (cons (match-beginning 1) (match-end 1))
                #f)))))

    (define (thing-at-point--bounds-of-well-formed-url beg end pt)
      (save-excursion
        (goto-char beg)
        (let ((url-beg #f) (paren-end #f) (regexp #f))
          (save-restriction
            (narrow-to-region beg end)
            ;; The scheme component must either match at BEG, or have no
            ;; other alphanumerical ASCII characters before it.
            (set! regexp (string-append
                          "\\(?:\\`\\|[^a-zA-Z0-9]\\)\\("
                          (or thing-at-point-beginning-of-url-regexp
                              (regexp-opt thing-at-point-uri-schemes))
                          "\\)"))
            (and (re-search-forward regexp end #t)
                 ;; URI must have non-empty contents.
                 (< (point) end)
                 (begin (set! url-beg (match-beginning 1)) url-beg)))
          (if url-beg
              (begin
            ;; If there is an open paren before the URI, truncate to the
            ;; matching close paren.  **The `set!`-as-value rule**: the
            ;; C's `setq` answers the value, Guile's `set!` answers the
            ;; unspecified value, so each set that is a test operand is
            ;; followed by the variable.
            (and (> url-beg (point-min))
                 (eq? (car-safe (syntax-after (- url-beg 1))) 4)
                 (save-restriction
                   (narrow-to-region (- url-beg 1) (min end (point-max)))
                   (begin
                     (set! paren-end
                           (ignore-errors
                             ;; Make the scan work inside comments.
                             (parameterize ((*parse-sexp-ignore-comments* #f))
                               (scan-lists (- url-beg 1) 1 0))))
                     paren-end))
                 (not (blink-matching-check-mismatch (- url-beg 1) paren-end))
                 (begin (set! end (- paren-end 1)) end))
            ;; Ensure PT is actually within BOUNDARY.
            (and (<= url-beg pt end) (cons url-beg end)))
              #f))))

    (define (thing-at-point-url-at-point . rest)
      "Return the URL around or before point.
If no URL is found, return nil.

If optional argument LAX is non-nil, look for URLs that are not
well-formed, such as foo@bar or <nobody>.

If optional argument BOUNDS is non-nil, it should be a cons cell of the
form (START . END), containing the beginning and end positions of the URI.

If the scheme component is absent, either because a URI delimited with
<url:...> lacks one, or because an ill-formed URI was found with LAX or
BOUNDS, try to add a scheme in the returned URI.  The scheme is chosen
heuristically: \"mailto:\" if the address looks like an email address,
\"ftp://\" if it starts with \"ftp\", etc."
      (let ((lax (and (pair? rest) (car rest)))
            (bounds (and (pair? rest) (pair? (cdr rest)) (cadr rest))))
        (unless bounds
          (set! bounds (thing-at-point-bounds-of-url-at-point lax)))
        (if (and bounds (< (car bounds) (cdr bounds)))
            (let ((str (buffer-substring-no-properties (car bounds)
                                                       (cdr bounds))))
              ;; If there is no scheme component, try to add one. Each
              ;; branch's answer is Emacs's whole `or` operand - a
              ;; failing test is #f, never the unspecified value.
              (unless (string-match "\\`[a-zA-Z][-a-zA-Z0-9+.]*:" str)
                (or
                 ;; If the URI has the form <foo@bar>, treat it
                 ;; according to `thing-at-point-default-mail-uri-scheme'.
                 ;; If there are no angle brackets, it must be mailto.
                 (if (string-match
                      "\\`[^:</>@]+@[-.0-9=&?$+A-Z_a-z~#,%;*]" str)
                     (let ((scheme (if (and (char=? (char-before (car bounds))
                                                    #\<)
                                            (char=? (char-after (cdr bounds))
                                                    #\>))
                                       thing-at-point-default-mail-uri-scheme
                                       "mailto")))
                       (if scheme
                           (begin (set! str (string-append scheme ":" str))
                                  str)
                           str))
                     #f)
                 ;; If the string is like <FOO>, where FOO is an
                 ;; existing user name on the system, treat that as an
                 ;; email address.
                 (if (and (string-match "\\`[[:alnum:]]+\\'" str)
                          (char=? (char-before (car bounds)) #\<)
                          (char=? (char-after (cdr bounds)) #\>)
                          (not (string-search
                                "~"
                                (expand-file-name (string-append "~" str)))))
                     (begin (set! str (string-append "mailto:" str)) str)
                     #f)
                 ;; If it looks like news.example.com, treat it as news.
                 (if (thing-at-point-newsgroup-p str)
                     (begin (set! str (string-append "news:" str)) str)
                     #f)
                 ;; If it looks like ftp.example.com, treat it as ftp.
                 (if (string-match "\\`ftp\\." str)
                     (begin (set! str (string-append "ftp://" str)) str)
                     #f)
                 ;; If it looks like www.example.com, treat it as https.
                 (if (string-match "\\`www\\." str)
                     (begin (set! str (string-append "https://" str)) str)
                     #f)
                 ;; Otherwise, it just isn't a URI.
                 (begin (set! str #f) #f)))
              str)
            #f)))

    (define (thing-at-point-newsgroup-p string)
      "Return STRING if it looks like a newsgroup name, else nil."
      (and (string-match thing-at-point-newsgroup-regexp string)
           (let ((heads thing-at-point-newsgroup-heads)
                 (ret #f))
             ;; The Gnus arm is not carried (see the header): no
             ;; `symbol-value`, no `obarrayp`/`gethash`, no Gnus.
             (or ret (not heads)
                 (let ((head (string-match "\\`\\([[:lower:]]+\\)\\." string)))
                   (and head
                        (begin (set! head (substring string 0 (match-end 1)))
                               head)
                        (member head heads)
                        (set! ret string))))
             ret)))

    (put 'url 'end-op (lambda () (end-of-thing 'url)))
    (put 'url 'beginning-op (lambda () (beginning-of-thing 'url)))

    (define (thing-at-point-looking-at regexp . rest)
      "Return non-nil if point is in or just after a match for REGEXP.
Set the match data from the earliest such match ending at or after
point.

Optional argument DISTANCE limits search for REGEXP forward and
back from point."
      (let* ((distance (and (pair? rest) (car rest)))
             (old (point))
             (beg (if distance (max (point-min) (- old distance)) (point-min)))
             (end (if distance (min (point-max) (+ old distance)) #f))
             (prev #f) (match #f))
        (save-excursion
          (goto-char beg)
          (let loop ()
            (set! prev (point))
            (set! match (re-search-forward regexp end #t))
            (when (and match (< (match-end 0) old))
              (goto-char (match-beginning 0))
              ;; Avoid inflooping when `regexp' matches the empty string.
              (unless (< prev (point)) (forward-char))
              (loop))))
        (and match (<= (match-beginning 0) old (match-end 0)))))

    ;;----------------------------------------------------------------
    ;; Email addresses (`:689')
    ;;------------------------------------------------------------------

        ;  A regular expression probably matching an email address.
(define thing-at-point-email-regexp
      "<?[-+_~a-zA-Z0-9/][-+_.~:a-zA-Z0-9/]*@[-a-zA-Z0-9]+[-.a-zA-Z0-9]*>?")

    (put 'email 'bounds-of-thing-at-point
         (lambda ()
           (let ((thing (thing-at-point-looking-at
                         thing-at-point-email-regexp 500)))
             (if thing
                 (let ((beginning (match-beginning 0))
                       (end (match-end 0)))
                   (cons beginning end))
                 #f))))

    (put 'email 'thing-at-point
         (lambda ()
           (let ((boundary-pair (bounds-of-thing-at-point 'email)))
             (if boundary-pair
                 (buffer-substring-no-properties
                  (car boundary-pair) (cdr boundary-pair))
                 #f))))

    ;;----------------------------------------------------------------
    ;; Buffer and region (`:718')
    ;;------------------------------------------------------------------

    (put 'buffer 'end-op (lambda () (goto-char (point-max))))
    (put 'buffer 'beginning-op (lambda () (goto-char (point-min))))
    (put 'region 'bounds-of-thing-at-point
         (lambda ()
           (if (use-region-p)
               (cons (region-beginning) (region-end))
               #f)))

    ;;----------------------------------------------------------------
    ;; UUID (`:727')
    ;;------------------------------------------------------------------

        ;  A regular expression matching a UUID.
    ;  See RFC 4122 for the description of the format.
(define thing-at-point-uuid-regexp
      (rx bow
          (repeat 8 hex-digit) "-"
          (repeat 4 hex-digit) "-"
          (repeat 4 hex-digit) "-"
          (repeat 4 hex-digit) "-"
          (repeat 12 hex-digit)
          eow))

    (put 'uuid 'bounds-of-thing-at-point
         (lambda ()
           (if (thing-at-point-looking-at thing-at-point-uuid-regexp 36)
               (cons (match-beginning 0) (match-end 0))
               #f)))

    ;;----------------------------------------------------------------
    ;; Aliases (`:745')
    ;;------------------------------------------------------------------

    (define (word-at-point . rest)
      "Return the word at point.  See `thing-at-point'."
      (thing-at-point 'word (and (pair? rest) (car rest))))

    (define (sentence-at-point . rest)
      "Return the sentence at point.  See `thing-at-point'."
      (thing-at-point 'sentence (and (pair? rest) (car rest))))

    (define (%end-of-file-error? e)
      ;; The C's `(end-of-file)` condition; this tree signals one kind
      ;; of error, so the message is the test - the adaptation
      ;; `kill-whole-line` documents for the same reason.
      ;;--------------------------------------------------------------
      (let ((text (error-message-string e)))
        (and (string? text)
             (string-prefix-p "End of file during parsing" text))))

    (define (thing-at-point--read-from-whole-string str)
      "Read a Lisp expression from STR.
Signal an error if the entire string was not used."
      (let* ((read-data (read-from-string str))
             (more-left
              (guard (e ((%end-of-file-error? e) #f))
                ;; The call to `ignore' suppresses a compiler warning.
                (ignore (read-from-string (substring str (cdr read-data))))
                #t)))
        (if more-left
            (error "Can't read whole string")
            (car read-data))))

    (define-obsolete-function-alias read-from-whole-string
      thing-at-point--read-from-whole-string "25.1"
      "This is an internal thingatpt function and should not be used.")

    (define (form-at-point . rest)
      (let* ((thing (and (pair? rest) (car rest)))
             (pred (and (pair? rest) (pair? (cdr rest)) (cadr rest)))
             (obj (thing-at-point (or thing 'sexp)))
             (sexp (if (stringp obj)
                       (ignore-errors
                         (thing-at-point--read-from-whole-string obj))
                       obj)))
        (if (or (not pred) (pred sexp)) sexp #f)))

    (define (sexp-at-point)
      "Return the sexp at point, or nil if none is found.
This is for returning the Lisp object represented by text at point;
use (thing-at-point \\='sexp) instead if you rather want the balanced
expression at point regardless of Lisp syntax."
      (form-at-point 'sexp))

    (define (symbol-at-point)
      "Return the symbol at point, or nil if none is found."
      (let ((thing (thing-at-point 'symbol)))
        (if thing (shorthands-intern thing) #f)))

        ;  A regexp matching a decimal number.
(define thing-at-point-decimal-regexp
      "-?[0-9]+\\.?[0-9]*")

        ;  A regexp matching a hexadecimal number.
(define thing-at-point-hexadecimal-regexp
      "\\(0x\\|#x\\)\\([a-fA-F0-9]+\\)")

    (define (number-at-point)
      "Return the number at point, or nil if none is found.
Decimal numbers like \"14\" or \"-14.5\", as well as hex numbers
like \"0xBEEF09\" or \"#xBEEF09\", are recognized."
      (cond
       ((thing-at-point-looking-at thing-at-point-hexadecimal-regexp 500)
        (string-to-number
         (buffer-substring (match-beginning 2) (match-end 2))
         16))
       ((thing-at-point-looking-at thing-at-point-decimal-regexp 500)
        (string-to-number
         (buffer-substring (match-beginning 0) (match-end 0))))
       (else #f)))

    (put 'number 'bounds-of-thing-at-point
         (lambda ()
           (and (or (thing-at-point-looking-at
                     thing-at-point-hexadecimal-regexp 500)
                    (thing-at-point-looking-at
                     thing-at-point-decimal-regexp 500))
                (cons (match-beginning 0) (match-end 0)))))
    (put 'number 'forward-op forward-word)
    (put 'number 'thing-at-point number-at-point)

    (define (list-at-point . rest)
      "Return the Lisp list at point, or nil if none is found.
If IGNORE-COMMENT-OR-STRING is non-nil comments and strings are
treated as white space."
      (let ((ppss (and (pair? rest) (car rest) (syntax-ppss))))
        (save-excursion
          ;; Emacs's `(nth 8 nil)` is nil; `(nth 8 #f)` raises here.
          (goto-char (or (and ppss (nth 8 ppss)) (point)))
          (form-at-point 'list listp))))

    ;;----------------------------------------------------------------
    ;; Provider helper functions (`:836')
    ;;------------------------------------------------------------------

    (define (thing-at-point-for-char-property property)
      "Return the \"thing\" at point.
Each \"thing\" is a region of text with the specified text PROPERTY (or
overlay) set."
      (or (get-char-property (point) property)
          (and (> (point) (point-min))
               (get-char-property (- (point) 1) property))))

    (define (forward-thing-for-char-property property . rest)
      "Move forward to the end of the next \"thing\".
If BACKWARD is non-nil, move backward to the beginning of the previous
\"thing\" instead."
      (let ((backward (and (pair? rest) (car rest)))
            (bounds (bounds-of-thing-at-point-for-char-property property)))
        (if backward
            (if (and bounds (> (point) (car bounds)))
                (goto-char (car bounds))
                ;; Emacs's `if` has two else forms here; Scheme needs
                ;; the `begin`.
                (begin
                  (goto-char (previous-single-char-property-change
                              (point) property))
                  (unless (get-char-property (point) property)
                    (goto-char (previous-single-char-property-change
                                (point) property)))))
            (if (and bounds (< (point) (cdr bounds)))
                (goto-char (cdr bounds))
                (begin
                  (unless (get-char-property (point) property)
                    (goto-char (next-single-char-property-change
                                (point) property)))
                  (goto-char (next-single-char-property-change
                              (point) property)))))))

    (define (bounds-of-thing-at-point-for-char-property property)
      "Determine the start and end buffer locations for the \"thing\" at point.
The \"thing\" is a region of text with the specified text PROPERTY (or
overlay) set."
      (let ((pos (point)))
        (if (or (get-char-property pos property)
                (and (> pos (point-min))
                     (begin (set! pos (- pos 1))
                            (get-char-property pos property))))
            (cons (previous-single-char-property-change
                   (min (+ pos 1) (point-max)) property)
                  (next-single-char-property-change pos property))
            #f)))

    ;;----------------------------------------------------------------
    ;; The forward movers (`intern-soft`'s stand-in)
    ;;------------------------------------------------------------------

    (set! %forward-thing-movers
          (list (cons 'word forward-word)
                (cons 'sentence forward-sentence)
                (cons 'whitespace forward-whitespace)
                (cons 'line forward-line)
                (cons 'page forward-page)
                (cons 'symbol forward-symbol)
                (cons 'sexp forward-sexp)
                (cons 'list forward-list)))

    ;; `read-library-name`'s default guess (`find-func.el:358`) - the seam
    ;; `files.scm` declares, installed here because `files` cannot import
    ;; this library (shorthands -> lisp-mode -> prog-mode -> files).
    (*thing-at-point-function* thing-at-point)

    ))
