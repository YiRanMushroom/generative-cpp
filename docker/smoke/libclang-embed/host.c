/* A program that is no clang executable embeds the compiler through
   libclang.dll (loaded at run time) and parses main.cpp, whose native call
   asks the compiler (std::meta::native::identifier_of). Expected output:
   "diagnostics: 0". The few libclang C API functions are declared here, so
   no clang-c headers are needed. */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <windows.h>

typedef struct {
  const void *data;
  unsigned private_flags;
} CXString;
typedef void *(*create_index_t)(int, int);
typedef int (*parse2_t)(void *, const char *, const char *const *, int, void *,
                        unsigned, unsigned, void **);
typedef unsigned (*num_diags_t)(void *);
typedef void *(*get_diag_t)(void *, unsigned);
typedef CXString (*format_diag_t)(void *, unsigned);
typedef unsigned (*default_opts_t)(void);
typedef const char *(*get_cstring_t)(CXString);

int main(int argc, char **argv) {
  /* libclang.dll's own dependencies (libc++.dll) are next to it: searched
     there with a full path and LOAD_WITH_ALTERED_SEARCH_PATH, as libclang
     users on Windows load it. */
  HMODULE L = LoadLibraryExA(argv[1], NULL, LOAD_WITH_ALTERED_SEARCH_PATH);
  if (!L) {
    printf("error: cannot load %s (%lu)\n", argv[1], GetLastError());
    return 1;
  }
#define GET(T, F) T F = (T)(void *)GetProcAddress(L, "clang_" #F)
  GET(create_index_t, createIndex);
  GET(parse2_t, parseTranslationUnit2FullArgv);
  GET(num_diags_t, getNumDiagnostics);
  GET(get_diag_t, getDiagnostic);
  GET(format_diag_t, formatDiagnostic);
  GET(default_opts_t, defaultDiagnosticDisplayOptions);
  GET(get_cstring_t, getCString);
  /* Diagnostics are printed to stderr too: those of a failed parse are not
     in a translation unit. */
  void *Idx = createIndex(0, 1);
  /* The full command line, from the clang.exe next to libclang.dll: the
     driver finds the package's headers (libc++) from the compiler's path, and
     clang_parseTranslationUnit2 would name it plain "clang". */
  char Clang[MAX_PATH];
  strcpy(Clang, argv[1]);
  char *Slash = strrchr(Clang, '\\');
  strcpy(Slash ? Slash + 1 : Clang, "clang.exe");
  const char **Args = malloc(sizeof(char *) * (argc - 2));
  Args[0] = Clang;
  for (int I = 3; I < argc; ++I)
    Args[I - 2] = argv[I];
  void *TU = 0;
  int E = parseTranslationUnit2FullArgv(Idx, argv[2], Args, argc - 2, 0, 0, 0,
                                        &TU);
  if (E != 0) {
    printf("error: parse failed (%d)\n", E);
    return 1;
  }
  unsigned N = getNumDiagnostics(TU);
  printf("diagnostics: %u\n", N);
  for (unsigned I = 0; I != N; ++I)
    printf("%s\n", getCString(formatDiagnostic(getDiagnostic(TU, I),
                                                defaultDiagnosticDisplayOptions())));
  return N == 0 ? 0 : 1;
}
