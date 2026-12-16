;; Tests for `(schemacs url url-parse)': GNU Emacs's
;; `lisp/url/url-parse.el' fields and `url-recreate-url'.  Expected
;; answers measured on Emacs 31.1 (`emacs -Q --batch`).

(import (scheme base) (scheme write)
        (only (srfi 64) test-equal test-begin test-end)
        (only (schemacs url url-parse)
              url-generic-parse-url url-recreate-url url-type url-user
              url-password url-host url-portspec url-filename url-target
              url-port url-path-and-query url-port-if-non-default))

(test-begin "schemacs_url_parse")

(test-equal "parse and recreate a URL"
  '("foo" "bob" "pass" "example.com" 42 "/a/b?x=1" "nose"
    "foo://bob:pass@example.com:42/a/b?x=1#nose" 42)
  (let ((u (url-generic-parse-url "foo://bob:pass@example.com:42/a/b?x=1#nose")))
    (list (url-type u) (url-user u) (url-password u) (url-host u)
          (url-portspec u) (url-filename u) (url-target u)
          (url-recreate-url u) (url-port u))))

(test-equal "http default port and path-and-query"
  '("http" "www.example.com" "/path?q=1" "frag"
    "http://www.example.com/path?q=1#frag" 80 ("/path" . "q=1") #f)
  (let ((u (url-generic-parse-url "http://www.example.com/path?q=1#frag")))
    (list (url-type u) (url-host u) (url-filename u) (url-target u)
          (url-recreate-url u) (url-port u) (url-path-and-query u)
          (url-port-if-non-default u))))

(test-end)
