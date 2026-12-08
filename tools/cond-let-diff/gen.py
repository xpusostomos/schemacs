# Generate the Emacs and Scheme sides of the cond-let differential
# from one table. Run with python3 -I tools/cond-let-diff/gen.py;
# README.md has the two commands that consume the files it writes.
cases = [
 # name, elisp form, scheme form
 ("cond-plain", "(cond-let (nil 'no) (t 'yes))", "(cond-let (#f 'no) (#t 'yes))"),
 ("cond-lone", "(cond-let (42))", "(cond-let (42))"),
 ("cond-lone-t", "(cond-let (t))", "(cond-let (t))"),
 ("cond-lone-fall", "(cond-let (nil) (5))", "(cond-let (#f) (5))"),
 ("cond-bind", "(cond-let ([x 1] [y 2] (list x y)))", "(cond-let (#(x 1) #(y 2) (list x y)))"),
 ("cond-bind-fail", "(cond-let ([x 1] [y nil] 'no) (t 'fell))", "(cond-let (#(x 1) #(y #f) 'no) (#t 'fell))"),
 ("cond-bind-second", "(cond-let ([x nil] 'no) ([y 2] (list y)))", "(cond-let (#(x #f) 'no) (#(y 2) (list y)))"),
 ("cond-bind-throw-nil", "(cond-let ([x 1] nil) (t 'next))", "(cond-let (#(x 1) #f) (#t 'next))"),
 ("cond-global", "(cond-let [[x 1] [y 2]] (t (list y x)))", "(cond-let #(#(x 1) #(y 2)) (#t (list y x)))"),
 ("cond-global-body", "(cond-let [[x 1] [y 2]] (t 'ok))", "(cond-let #(#(x 1) #(y 2)) (#t 'ok))"),
 ("cond-global-lone", "(cond-let [[x 5]] (x))", "(cond-let #(#(x 5)) (x))"),
 ("cond-global-star-lone", "(cond-let* [[x 1] [y (+ x 1)]] (y))", "(cond-let* #(#(x 1) #(y (+ x 1))) (y))"),
 ("cond-global-fall", "(cond-let [[x 5]] (nil 'never))", "(cond-let #(#(x 5)) (#f 'never))"),
 ("cond-parallel", "(let ((y 10)) (cond-let ([x y] [y 1] (list x y))))", "(let ((y 10)) (cond-let (#(x y) #(y 1) (list x y))))"),
 ("cond-star-seq", "(cond-let* ([x 1] [y (+ x 1)] (list x y)))", "(cond-let* (#(x 1) #(y (+ x 1)) (list x y)))"),
 ("cond-star-underscore", "(cond-let* ([_ 1] [x 2] x))", "(cond-let* (#(_ 1) #(x 2) x))"),
 ("cond-final-t", "(cond-let (nil 'a) (t 'b))", "(cond-let (#f 'a) (#t 'b))"),
 ("cond-cond-only-fall", "(cond-let ((+ 1 2)) (t 'b))", "(cond-let ((+ 1 2)) (#t 'b))"),
 ("cond-star-lone", "(cond-let* (nil 'a) (5) (t 'b))", "(cond-let* (#f 'a) (5) (#t 'b))"),
 ("cond-star-global", "(cond-let* [[a 1] [b (+ a 1)]] (t (list a b)))", "(cond-let* #(#(a 1) #(b (+ a 1))) (#t (list a b)))"),
 ("cond-plain-multi", "(cond-let ((+ 1 2) 'one 'two))", "(cond-let ((+ 1 2) 'one 'two))"),
 ("and$-chain", "(cond-let--and$ 1 (+ $ 1) (* $ 2))", "(cond-let--and$ 1 (+ $ 1) (* $ 2))"),
 ("and$-fail-mid", "(cond-let--and$ 1 nil (* $ 2))", "(cond-let--and$ 1 #f (* $ 2))"),
 ("and$-fail-first", "(cond-let--and$ nil 2)", "(cond-let--and$ #f 2)"),
 ("and$-two", "(cond-let--and$ 1 2)", "(cond-let--and$ 1 2)"),
 ("and$-zero", "(cond-let--and$ 0 2)", "(cond-let--and$ 0 2)"),
 ("and$-three", "(cond-let--and$ 1 nil 3)", "(cond-let--and$ 1 #f 3)"),
 ("and$-last-nil", "(cond-let--and$ 1 2 nil)", "(cond-let--and$ 1 2 #f)"),
 ("and$-shadow", "(let (($ 9)) (list (cond-let--and$ 1 (+ $ 1)) $))", "(let (($ 9)) (list (cond-let--and$ 1 (+ $ 1)) $))"),
 ("and$-empty-list", "(cond-let--and$ 1 '())", "(cond-let--and$ 1 '())"),
 ("thread$", "(cond-let--thread$ 1 (+ $ 1) (* $ 2))", "(cond-let--thread$ 1 (+ $ 1) (* $ 2))"),
 ("thread$-nil", "(cond-let--thread$ nil 2)", "(cond-let--thread$ #f 2)"),
 ("when$", "(cond-let--when$ 5 (list $))", "(cond-let--when$ 5 (list $))"),
 ("when$-nil", "(cond-let--when$ nil (list $))", "(cond-let--when$ #f (list $))"),
 ("when$-zero", "(cond-let--when$ 0 $)", "(cond-let--when$ 0 $)"),
 ("if-let*-then", "(cond-let--if-let* ((x 5)) (list x) 'no)", "(cond-let--if-let* (#(x 5)) (list x) 'no)"),
 ("if-let*-else", "(cond-let--if-let* ((x nil)) (list x) 'no)", "(cond-let--if-let* (#(x #f)) (list x) 'no)"),
 ("if-let*-noelse", "(cond-let--if-let* ((x nil)) (list x))", "(cond-let--if-let* (#(x #f)) (list x))"),
 ("if-let*-multielse", "(cond-let--if-let* ((x nil)) x (list 'a) 'end)", "(cond-let--if-let* (#(x #f)) x (list 'a) 'end)"),
 ("if-let-then", "(cond-let--if-let ((x 5)) (list x) 'no)", "(cond-let--if-let (#(x 5)) (list x) 'no)"),
 ("if-let-parallel-fail", "(cond-let--if-let ((x nil) (y 2)) (list x y) 'no)", "(cond-let--if-let (#(x #f) #(y 2)) (list x y) 'no)"),
 ("if-let-underscore", "(cond-let--if-let ((_ 5)) 'then 'else)", "(cond-let--if-let (#(_ 5)) 'then 'else)"),
 ("if-let-empty", "(cond-let--if-let () 'then 'else)", "(cond-let--if-let () 'then 'else)"),
 ("if-let*-empty", "(cond-let--if-let* () 'then 'else)", "(cond-let--if-let* () 'then 'else)"),
 ("when-let*-body", "(cond-let--when-let* ((x 5)) (list x))", "(cond-let--when-let* (#(x 5)) (list x))"),
 ("when-let*-fail", "(cond-let--when-let* ((x nil)) (list x))", "(cond-let--when-let* (#(x #f)) (list x))"),
 ("when-let*-seq", "(cond-let--when-let* ((x 1) (y (+ x 1))) (list y))", "(cond-let--when-let* (#(x 1) #(y (+ x 1))) (list y))"),
 ("when-let-parallel", "(let ((x 10)) (cond-let--when-let ((x 1) (y x)) (list x y)))", "(let ((x 10)) (cond-let--when-let (#(x 1) #(y x)) (list x y)))"),
 ("and-let*-value", "(cond-let--and-let* ((x 5)))", "(cond-let--and-let* (#(x 5)))"),
 ("and-let*-nil", "(cond-let--and-let* ((x nil)))", "(cond-let--and-let* (#(x #f)))"),
 ("and-let*-empty-list", "(cond-let--and-let* ((x '())))", "(cond-let--and-let* (#(x '())))"),
 ("and-let-value", "(cond-let--and-let ((x 5)))", "(cond-let--and-let (#(x 5)))"),
 ("and-let*-body", "(cond-let--and-let* ((x 5)) (list x))", "(cond-let--and-let* (#(x 5)) (list x))"),
 ("and-let-body", "(cond-let--and-let ((x 1) (y 2)) (list x y))", "(cond-let--and-let (#(x 1) #(y 2)) (list x y))"),
 ("and-let-underscore", "(cond-let--and-let ((x 1) (_ 2)) (list x))", "(cond-let--and-let (#(x 1) #(_ 2)) (list x))"),
 ("when-let*-underscore", "(cond-let--when-let* ((_ 1) (x 2)) x)", "(cond-let--when-let* (#(_ 1) #(x 2)) x)"),
 ("when-let-underscore", "(cond-let--when-let ((_ 1) (x 2)) x)", "(cond-let--when-let (#(_ 1) #(x 2)) x)"),
 ("when-let*-empty-var", "(cond-let--when-let* () 'body)", "(cond-let--when-let* () 'body)"),
 ("and-let*-empty-var", "(cond-let--and-let* () 'body)", "(cond-let--and-let* () 'body)"),
 ("and-let-empty-var", "(cond-let--and-let () 'body)", "(cond-let--and-let () 'body)"),
 ("while-let*-three", "(let ((n 0)) (cond-let--while-let* ((x (and (< n 3) (setq n (1+ n))))) 'body) n)",
                     "(let ((n 0)) (cond-let--while-let* (#(x (and (< n 3) (begin (set! n (+ n 1)) n)))) 'body) n)"),
 ("while-let*-underscore", "(let ((n 0)) (cond-let--while-let* ((_ (and (< n 2) (setq n (1+ n))))) nil) n)",
                           "(let ((n 0)) (cond-let--while-let* (#(_ (and (< n 2) (begin (set! n (+ n 1)) n)))) #f) n)"),
 ("while-let*-nil", "(let ((n 0)) (cond-let--while-let* ((x (and (< n 2) (setq n (1+ n)))))) n)",
                    "(let ((n 0)) (cond-let--while-let* (#(x (and (< n 2) (begin (set! n (+ n 1)) n))))) n)"),
 ("while-let-two", "(let ((n 0) (x 5)) (cond-let--while-let ((y (and (< n 3) (setq n (1+ n)))) (z (* 2 x))) 'body) n)",
                   "(let ((n 0) (x 5)) (cond-let--while-let (#(y (and (< n 3) (begin (set! n (+ n 1)) n))) #(z (* 2 x))) 'body) n)"),
 ("when-let*-empty-list", "(cond-let--when-let* ((x '())) (list x))", "(cond-let--when-let* (#(x '())) (list x))"),
]

el = [r''';; Generated by gen-condlet-diff.py - the Emacs side.
(require 'cond-let)
(defun cl-show (x)
  (cond ((eq x t) "t")
        ((null x) "nil")
        ((stringp x) (format "\"%s\"" x))
        ((symbolp x) (symbol-name x))
        ((integerp x) (number-to-string x))
        ((consp x) (concat "(" (mapconcat #'cl-show x " ") ")"))
        (t (format "%S" x))))
''']
sc = [r'''(import (scheme base) (scheme write)
        (only (ice-9 exceptions) exception-message)
        (schemacs external cond-let cond-let))

(define (cl-show x)
  (cond ((eq? x #t) "t")
        ((eq? x #f) "nil")
        ((null? x) "nil")
        ((string? x) (string-append "\"" x "\""))
        ((symbol? x) (symbol->string x))
        ((integer? x) (number->string x))
        ((pair? x)
         (let loop ((l x) (parts '()))
           (cond ((null? l) (string-append "(" (join (reverse parts) " ") ")"))
                 ((pair? l) (loop (cdr l) (cons (cl-show (car l)) parts)))
                 (else (string-append "(" (join (reverse parts) " ") " . "
                                      (cl-show l) ")")))))
        (else (object->string x))))

(define (join lst sep)
  (if (null? lst) ""
      (let loop ((l (cdr lst)) (acc (car lst)))
        (if (null? l) acc
            (loop (cdr l) (string-append acc sep (car l)))))))
''']
for name, e, s in cases:
    el.append('(princ (concat "%s => " (condition-case e (cl-show %s) (error (concat "error: " (error-message-string e)))) "\\n"))\n' % (name, e))
    sc.append('(display (string-append "%s => " (guard (e (#t (string-append "error: " (exception-message e)))) (cl-show %s))))\n(newline)\n' % (name, s))
import os
out=os.path.dirname(os.path.abspath(__file__))
open(os.path.join(out,'cond-let-diff.el'),'w').write(''.join(el))
open(os.path.join(out,'cond-let-diff.scm'),'w').write(''.join(sc))
print('wrote', len(cases), 'cases')
