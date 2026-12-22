;; `(schemacs apropos)` - the pattern half of `apropos.el`. Every
;; expectation below is Emacs 31.1's own answer for the same pattern,
;; measured with `(apropos-parse-pattern PATTERN)' in `emacs -Q --batch'
;; and read off the six variables the call leaves behind. The word lists
;; come out *reversed* because both implementations cons onto them while
;; walking the pattern.

(import (scheme base)
        (only (srfi 64) test-assert test-equal test-begin test-end)
        (schemacs apropos))

(define (state)
  (list apropos-pattern apropos-pattern-quoted apropos-regexp
        apropos-words apropos-all-words apropos-all-words-regexp))

(test-begin "schemacs_apropos")

;; A word is looked up in `apropos-synonyms`: "find" is the standard
;; term of ("find" "open" "edit"), so both the word and the alternation
;; for the *all-words* regexp become that list; the words regexp uses
;; the word itself for the standard term.
(apropos-parse-pattern (list "find"))
(test-equal "one word, with its synonyms in the all-words regexp"
  (list "find" "find" "find" (list "find")
        (list "find\\|open\\|edit") "find\\|open\\|edit")
  (state))

;; "file" is not a standard term but it is an *alternative* of none of
;; the lists, so `apropos-words' keeps "file" and only the all-words
;; regexp is unchanged for it. The word order is the cons order.
(apropos-parse-pattern (list "find" "file"))
(test-equal "two words make a two-permutation regexp"
  (list "find file" "find file"
        "\\(?:file\\).*?\\(?:find\\)\\|\\(?:find\\).*?\\(?:file\\)"
        (list "file" "find")
        (list "file" "find\\|open\\|edit")
        "\\(?:file\\).+\\(?:find\\|open\\|edit\\)\\|\\(?:find\\|open\\|edit\\).+\\(?:file\\)")
  (state))

;; A word with no synonym list at all is its own alternation.
(apropos-parse-pattern (list "kill" "yank" "zzz"))
(test-equal "an unknown word is not an error"
  (list "kill yank zzz" "kill yank zzz"
        "\\(?:zzz\\).*?\\(?:yank\\|kill\\)\\|\\(?:yank\\).*?\\(?:zzz\\|kill\\)\\|\\(?:kill\\).*?\\(?:zzz\\|yank\\)"
        (list "zzz" "yank" "kill")
        (list "zzz" "yank\\|paste" "kill\\|cut")
        "\\(?:zzz\\).+\\(?:yank\\|paste\\|kill\\|cut\\)\\|\\(?:yank\\|paste\\).+\\(?:zzz\\|kill\\|cut\\)\\|\\(?:kill\\|cut\\).+\\(?:zzz\\|yank\\|paste\\)")
  (state))

;; A string is a regexp: it is quoted for `apropos-pattern-quoted' and
;; used as it stands otherwise; the word list is emptied.
(apropos-parse-pattern "a.*b")
(test-equal "a string is a regexp, and clears the word lists"
  (list "a.*b" "a\\.\\*b" "a.*b" '() '() "a.*b")
  (state))

(apropos-parse-pattern "find\\|open")
(test-equal "the quoted pattern escapes the backslash too"
  (list "find\\|open" "find\\\\|open" "find\\|open" '() '()
        "find\\|open")
  (state))

;; MULTILINE-P swaps the "wildcard" between words: `[^b-a]*?' for the
;; words regexp and `[^b-a]+?' for the all-words one, which match
;; across newlines (the [^b-a] range is empty, so it matches any
;; character).
(apropos-parse-pattern (list "find" "file") #t)
(test-equal "the multiline wildcards"
  (list "\\(?:file\\)[^b-a]*?\\(?:find\\)\\|\\(?:find\\)[^b-a]*?\\(?:file\\)"
        "\\(?:file\\)[^b-a]+?\\(?:find\\|open\\|edit\\)\\|\\(?:find\\|open\\|edit\\)[^b-a]+?\\(?:file\\)")
  (list apropos-regexp apropos-all-words-regexp))

;; A failed parse leaves nothing behind: the variables are Emacs's.
(test-assert "the state variables exist after a parse"
             (and (string? apropos-pattern)
                  (string? apropos-pattern-quoted)
                  (string? apropos-regexp)))

;; Emacs's `(setq apropos-regexp ...)' is the function's return value,
;; which `xref-apropos-regexp' relies on.
(test-equal "apropos-parse-pattern returns the regexp it computed"
  (list "a.*b" "find")
  (list (apropos-parse-pattern "a.*b")
        (apropos-parse-pattern (list "find"))))

(test-end "schemacs_apropos")
