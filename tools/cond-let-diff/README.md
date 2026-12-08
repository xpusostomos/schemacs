# cond-let differential

Compares `(schemacs external cond-let cond-let)` with the upstream
`cond-let.el` on the same forms. The table in `gen.py` is the source of
truth: it writes the Emacs side (`cond-let-diff.el`, using the private
`cond-let--...` names) and the Scheme side (`cond-let-diff.scm`).

    python3 -I tools/cond-let-diff/gen.py
    emacs -Q --batch -L /home/chris/GITE/cond-let -l cond-let \
          -l tools/cond-let-diff/cond-let-diff.el > /tmp/emacs.out 2>/dev/null
    guile -L . --no-auto-compile -s tools/cond-let-diff/cond-let-diff.scm > /tmp/scheme.out 2>&1
    diff -u /tmp/emacs.out /tmp/scheme.out

Current state: **65 cases, identical**, interpreted and compiled (add
`guile -L . -c '(compile-file "tools/cond-let-diff/cond-let-diff.scm")'`
before the run to check the compiled expansion).

Both sides print with a normalising `cl-show`: `#t` -> `t`, `#f` and
`'()` -> `nil`, so the Scheme empty list and Elisp nil compare equal -
that is the standing data-model gap, not a passing answer for the
`if`-test of a returned value.

Add a case to the table (with both spellings) whenever a cond-let
behaviour is touched; the three `cond-global-*` rows exist because a
`setq`-versus-`push` bug in the clause walker was invisible to the
values of every earlier row.
