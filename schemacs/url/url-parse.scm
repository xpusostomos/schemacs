(define-library (schemacs url url-parse)
  ;; GNU Emacs's `lisp/url/url-parse.el' in file order.
  ;;
  ;; Named departures:
  ;;   * `url-parse-syntax-table` is built here from the standard table
  ;;     with the same five entries `url-vars.el:405-413' writes (the
  ;;     full `url-vars.el' and `url-methods.el' are not ported; the
  ;;     `url-scheme-get-property' seam below stands in for the latter's
  ;;     lazy backend loading, answering the default properties).
  ;;   * `url` is a record type with accessors `url-type`, ... and
  ;;     `url-p`; the constructor is a wrapper with Emacs's nine
  ;;     optional arguments.
  ;;   * `with-temp-buffer` body's `(let ((deactivate-mark nil)) ...)`
  ;;     is omitted: `deactivate-mark` is a buffer-local slot keyed by
  ;;     the symbol, and the temp buffer's own value is discarded when
  ;;     it is killed.
  ;;   * `url-unhex-string` lives in `(schemacs url url-util)`.

  (import (scheme base)
          (only (guile) catch)
          (only (schemacs fns) concat mapconcat plist-get nth)
          (only (schemacs data) string-to-number functionp)
          (only (schemacs casefiddle) downcase)
          (only (schemacs syntax)
                copy-syntax-table standard-syntax-table modify-syntax-entry
                set-syntax-table skip-chars-forward)
          (only (schemacs subr) with-temp-buffer)
          (only (schemacs cmds) forward-char)
          (only (schemacs eval) funcall)
          (only (schemacs buffer) erase-buffer *inhibit-read-only*)
          (only (schemacs editfns)
                insert goto-char point point-min point-max
                buffer-substring delete-region)
          (only (schemacs search)
                looking-at string-match match-beginning match-end match-string)
          (only (schemacs auth-source) auth-source-search)
          (only (schemacs url url-util) url-unhex-string))

  (export url-p url-parse-make-urlobj url-type set!url-type
          url-user set!url-user url-password set!url-password
          url-host set!url-host url-portspec set!url-portspec
          url-filename set!url-filename url-target set!url-target
          url-attributes set!url-attributes url-fullness
          set!url-fullness url-silent set!url-silent
          url-use-cookies set!url-use-cookies
          url-asynchronous set!url-asynchronous
          url-port url-path-and-query url-port-if-non-default
          url-recreate-url url-generic-parse-url url-bit-for-url
          url-user-for-url url-password-for-url
          *url-scheme-get-property-function* url-scheme-get-property
          url-parse-syntax-table)

  (begin

    ;; `url-vars.el:405' - the entries url-parse relies on.
    (define url-parse-syntax-table
      (let ((table (copy-syntax-table (standard-syntax-table))))
        (modify-syntax-entry #\' "\"" table)
        (modify-syntax-entry (integer->char 96) "\"" table)
        (modify-syntax-entry #\< "(>" table)
        (modify-syntax-entry #\> ")<" table)
        (modify-syntax-entry #\/ " " table)
        table))

    (define-record-type <url>
      (%make-url type user password host portspec filename target
                 attributes fullness silent use-cookies asynchronous)
      url-p
      (type url-type set!url-type)
      (user url-user set!url-user)
      (password url-password set!url-password)
      (host url-host set!url-host)
      (portspec url-portspec set!url-portspec)
      (filename url-filename set!url-filename)
      (target url-target set!url-target)
      (attributes url-attributes set!url-attributes)
      (fullness url-fullness set!url-fullness)
      (silent url-silent set!url-silent)
      (use-cookies url-use-cookies set!url-use-cookies)
      (asynchronous url-asynchronous set!url-asynchronous))

    (define (url-parse-make-urlobj . args)
      ;; GNU Emacs's `url-parse-make-urlobj' constructor: the nine
      ;; optional fields default to nil; `use-cookies' and
      ;; `asynchronous' default to t (`url-parse.el:33-44').
      (let* ((a (append args (make-list (max 0 (- 9 (length args))) #f)))
             (type (list-ref a 0)) (user (list-ref a 1))
             (password (list-ref a 2)) (host (list-ref a 3))
             (portspec (list-ref a 4)) (filename (list-ref a 5))
             (target (list-ref a 6)) (attributes (list-ref a 7))
             (fullness (list-ref a 8)))
        (%make-url type user password host portspec filename target
                   attributes fullness #f #t #t)))

    (define *url-scheme-get-property-function*
      (make-parameter
       (lambda (scheme property)
         ;; No url-* backend library exists in this tree: answer the
         ;; default properties `url-methods.el:47' gives an unknown
         ;; scheme, plus the default ports of the common backends
         ;; (url-http.el, url-https, url-ftp.el, url-imap.el, url-irc.el,
         ;; url-ldap.el, url-file.el).
         (let ((scheme (downcase scheme)))
           (case property
           ((default-port)
            (cond ((string=? scheme "http") 80)
                  ((string=? scheme "https") 443)
                  ((string=? scheme "ftp") 21)
                  ((string=? scheme "file") 21)
                  ((string=? scheme "imap") 143)
                  ((string=? scheme "irc") 6667)
                  ((string=? scheme "ircs") 6697)
                  ((string=? scheme "ldap") 389)
                  (else 0)))
           ((name) "unknown")
           ((asynchronous-p) #f)
           ((expand-file-name) #f)
           ((parse-url) url-generic-parse-url)
           ((file-directory-p) #f)
           ((file-truename) #f)
           ((file-exists-p) #f)
           ((file-attributes) #f)
           (else #f))))))

    (define (url-scheme-get-property scheme property)
      ;; GNU Emacs's `url-scheme-get-property' (`url-methods.el:111'):
      ;; the seam is this tree's stand-in for the lazy backend load.
      ((*url-scheme-get-property-function*) scheme property))

    (define (url-port urlobj)
      "Return the port number for the URL specified by URLOBJ.
If the port spec is nil (i.e. URLOBJ specifies no port number),
return the default port number for URLOBJ's scheme."
      (or (url-portspec urlobj)
          (if (url-type urlobj)
              (url-scheme-get-property (url-type urlobj) 'default-port))))

    (define (url-path-and-query urlobj)
      "Return the path and query components of URLOBJ.
These two components are stored together in the FILENAME slot of
the object.  The return value of this function is (PATH . QUERY),
where each of PATH and QUERY are strings or nil."
      (let ((name (url-filename urlobj))
            (path #f) (query #f))
        (when name
          (if (string-match "\\?" name)
              (begin
                (set! path (substring name 0 (match-beginning 0)))
                (set! query (substring name (match-end 0))))
              (set! path name)))
        (cons path query)))

    (define (url-port-if-non-default urlobj)
      "Return the port number specified by URLOBJ, if it is not the default.
If the specified port number is the default, return nil."
      (let ((port (url-portspec urlobj))
            (type #f))
        (and port
             (or (not (begin (set! type (url-type urlobj)) type))
                 (not (equal? port
                              (url-scheme-get-property type 'default-port))))
             port)))

    (define (url-recreate-url urlobj)
      "Recreate a URL string from the parsed URLOBJ."
      (let* ((type (url-type urlobj))
             (user (url-user urlobj))
             (pass (url-password urlobj))
             (host (url-host urlobj))
             (port (url-port-if-non-default urlobj))
             (file0 (url-filename urlobj))
             (file (if (and (string=? "file" type)
                            file0
                            (string-match "^[A-Za-z]:[/\\]" file0))
                       (concat "/" file0)
                       file0))
             (frag (url-target urlobj)))
        (concat (if type (concat type ":") #f)
                (if (url-fullness urlobj) "//" #f)
                (if (or user pass)
                    (concat user
                            (if pass (concat ":" pass) #f)
                            "@")
                    #f)
                host
                (if port (string-append ":" (number->string (url-port urlobj))) #f)
                (or file "/")
                (if frag (concat "#" frag) #f))))

    (define (url-generic-parse-url url)
      "Return an URL-struct of the parts of URL.
The CL-style struct contains the following fields:

TYPE     is the URI scheme (string or nil).
USER     is the user name (string or nil).
PASSWORD is the password (string [deprecated] or nil).
HOST     is the host (a registered name, IP literal in square
         brackets, or IPv4 address in dotted-decimal form).
PORTSPEC is the specified port (a number), or nil.
FILENAME is the path AND the query component of the URI.
TARGET   is the fragment identifier component (used to refer to a
         subordinate resource, e.g. a part of a document).
ATTRIBUTES is nil; this slot originally stored the attribute and
         value alists for IMAP URIs, but this feature was removed
         since it conflicts with RFC 3986.
FULLNESS is non-nil if the hierarchical sequence component of
         the URL starts with two slashes, \"//\"."
      (if (or (not url) (null? url))
          (url-parse-make-urlobj)
          (with-temp-buffer
            (set-syntax-table url-parse-syntax-table)
            (erase-buffer)
            (insert url)
            (goto-char (point-min))
            (let ((save-pos (point))
                  (scheme #f) (user #f) (pass #f) (host #f) (port #f)
                  (file #f) (fragment #f) (full #f))
              ;; 3.1 Scheme
              (when (looking-at "\\([a-zA-Z][-a-zA-Z0-9+.]*\\):")
                (goto-char (match-end 0))
                (set! save-pos (point))
                (set! scheme (downcase (match-string 1))))
              ;; 3.2 Authority
              (when (looking-at "//")
                (set! full #t)
                (forward-char 2)
                (set! save-pos (point))
                (skip-chars-forward "^/?#")
                (set! host (buffer-substring save-pos (point)))
                ;; 3.2.1 User Information
                (if (string-match "^\\([^@]+\\)@" host)
                    (begin
                      (set! user (match-string 1 host))
                      (set! host (substring host (match-end 0)))))
                (if (and user (string-match "\\`\\([^:]*\\):\\(.*\\)" user))
                    (begin
                      (set! pass (match-string 2 user))
                      (set! user (match-string 1 user))))
                (cond
                 ((string-match "^\\(\\[[^]]+\\]\\)\\(?::\\([0-9]*\\)\\)?$" host)
                  (set! port (match-string 2 host))
                  (set! host (match-string 1 host)))
                 ((string-match ":\\([0-9]*\\)$" host)
                  (set! port (match-string 1 host))
                  (set! host (substring host 0 (match-beginning 0)))))
                (cond ((equal? port "")
                       (set! port #f))
                      (port
                       (set! port (string-to-number port))))
                (set! host (downcase host)))
              (set! save-pos (point))
              (when (and (string=? "file" (or scheme ""))
                         (looking-at "/[A-Za-z]:[/\\]"))
                (forward-char)
                (set! save-pos (point)))
              (if (string=? "data" (or scheme ""))
                  (set! file (buffer-substring save-pos (point-max)))
                  (begin
                    ;; 3.3 Path
                    (skip-chars-forward "^?#")
                    ;; 3.4 Query
                    (when (looking-at "\\?")
                      (skip-chars-forward "^#"))
                    (set! file (buffer-substring save-pos (point)))
                    ;; 3.5 Fragment
                    (when (looking-at "#")
                      (let ((opoint (point)))
                        (forward-char 1)
                        (set! fragment (buffer-substring (point) (point-max)))
                        (delete-region opoint (point-max))))))
              (if (and host (string-match "%[0-9][0-9]" host))
                  (set! host (url-unhex-string host)))
              (url-parse-make-urlobj scheme user pass host port file
                                     fragment #f full)))))

    (define-syntax url-bit-for-url
      (syntax-rules ()
        ((_ method lookfor url)
         (let* ((urlobj (url-generic-parse-url url))
                (bit (funcall method urlobj))
                (methods (list url-recreate-url url-host))
                (auth-info #f))
           (let loop ()
             (cond
              ((or (not bit) (null? methods)) bit)
              (else
               (let* ((m (car methods))
                      (ho (funcall m urlobj)))
                 (set! methods (cdr methods))
                 (set! auth-info
                       (auth-source-search ':max 1 ':host ho
                                           ':port (url-type urlobj)))
                 (set! bit (plist-get (nth 0 auth-info) lookfor))
                 (when (functionp bit)
                   (set! bit (funcall bit)))
                 (loop)))))))))

    (define (url-user-for-url url)
      "Attempt to use .authinfo to find a user for this URL."
      (url-bit-for-url url-user ':user url))

    (define (url-password-for-url url)
      "Attempt to use .authinfo to find a password for this URL."
      (url-bit-for-url url-password ':secret url))

    ))
