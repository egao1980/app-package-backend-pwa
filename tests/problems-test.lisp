(in-package #:app-package-backend-pwa/tests)

(deftest a-good-description-has-no-problem
  (with-fixture (dir bundle)
    (ok (null (kinds (application dir)
                     (make-pwa-backend :styles '("style.css") :scripts '("page.js")
                                       :start-url "./?from=icon"))))))

(deftest it-has-to-be-installable
  (with-fixture (dir bundle)
    (ok (equal '(:missing-icons)
               (kinds (application dir :icons nil) (make-pwa-backend))))
    (ok (equal '(:small-icon)
               (kinds (application dir :icons (make-icon-set :sources (list (png 256))))
                      (make-pwa-backend))))
    (dolist (url '("/" "../" "./other.html" "https://example.org/" ""))
      (ok (equal '(:bad-start-url) (kinds (application dir) (make-pwa-backend :start-url url)))
          url))
    (ok (null (kinds (application dir :payloads (list (literal "other.html" "")))
                     (make-pwa-backend :start-url "./other.html"))))))

(deftest the-program-is-a-world
  (with-fixture (dir bundle)
    (write-file dir "bundle/bundle.sexp" (manifest-text :keep-functions '("hello:start")))
    (ok (equal '(:missing-entry-function) (kinds (application dir) (make-pwa-backend))))
    (ok (equal '(:function-not-kept)
               (kinds (application dir) (make-pwa-backend :entry-function "hello:answer")))
        "a stripped world does not have it")
    (uiop:delete-file-if-exists (merge-pathnames "bundle/js/modules.js" dir))
    (write-file dir "bundle/bundle.sexp" (manifest-text))
    (ok (equal '(:missing-file) (kinds (application dir) (make-pwa-backend))))
    (uiop:delete-file-if-exists (merge-pathnames "bundle/bundle.sexp" dir))
    (ok (equal '(:not-a-world) (kinds (application dir) (make-pwa-backend))))))

(deftest threads-need-their-virtual-machine
  (with-fixture (dir bundle)
    (let ((backend (make-pwa-backend :threads 4 :host-headers t)))
      (ok (equal '(:missing-file :missing-file) (kinds (application dir) backend)))
      (let ((app (application dir :payloads
                              (list (literal "miser-worker-threads.js" "js" :program)
                                    (literal "miser-worker-threads.wasm" "wasm" :program)))))
        (ok (null (kinds app backend)))
        (ok (not (member "miser-worker.js" (file-paths (stage-application app backend))
                         :test #'string=))
            "the one without threads is left out")))))

(defun page (&rest lines)
  (format nil "<!DOCTYPE html><head><link rel=manifest href=manifest.webmanifest>~
               <script src=pwa.js></script></head><body>~{~A~}</body>" lines))

(deftest what-the-page-loads-is-kept
  (with-fixture (dir bundle)
    (ok (equal '(:missing-file) (kinds (application dir)
                                       (make-pwa-backend :worker-scripts '("wire.js")))))
    (ok (equal '(:page-file) (kinds (application dir)
                                    (make-pwa-backend :scripts '("no.js")))))
    (flet ((page-problems (html &rest payloads)
             (mapcar (lambda (problem)
                       (list (problem-kind problem) (problem-subject problem)))
                     (application-problems
                      (application dir :payloads (list* (literal "index.html" html) payloads))
                      (make-pwa-backend)))))
      (ok (null (page-problems
                 (page "<script src='./page.js?v=1'></script>"
                       "<img src='data:image/png;base64,AA'>"
                       "<script src='https://example.org/x.js'></script>"
                       "<script>inline()</script>"))))
      (ok (equal '((:page-file "data/a.png"))
                 (page-problems (page "<img src='data/a.png'>")
                                (literal "a.png" "png" :data)))
          "it would be missing with no network")
      (ok (equal '((:page-file "/page.js"))
                 (page-problems (page "<script src='/page.js'></script>")))
          "the root of the host is not the application's directory")
      (ok (equal '((:page-without-file "manifest.webmanifest") (:page-without-file "pwa.js"))
                 (page-problems "<h1>hello</h1>"))))))

(deftest the-backends-own-files
  (with-fixture (dir bundle)
    (ok (equal '(:reserved-path)
               (kinds (application dir :payloads (list (literal "sw.js" "mine")))
                      (make-pwa-backend))))))

(deftest the-protocols-problems-come-first
  (with-fixture (dir bundle)
    (ok (equal '(:missing-source :missing-icons)
               (kinds (application dir :icons nil
                                   :payloads (list (make-payload :source #p"/no/such/file")))
                      (make-pwa-backend))))))
