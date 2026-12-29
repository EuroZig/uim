/* A shell in C++ on the header of speech_machine.zig: it compiles with every warning as an error,
 * so the words that take the language and the platform stay usable from C++. */
#include "speech.h"

int speech_cpp_shell_main();
int speech_cpp_shell_main() {
    const sp_Language language = SP_Language_english;
    const sp_Platform platform = SP_Platform_desktop;
    const char *open = sp_text(language, platform, SP_TEXT_open);
    const char *turn = sp_Turn_text(language, platform, SP_Turn_previous);
    const char *find = sp_Find_label(language, platform, SP_Find_query);
    const char *created = sp_create_failure_text(language, platform, SP_CREATE_FAILURE_MEMORY);
    return sp_speech(language, platform) == 0 && open && turn && find && created ? 0 : 1;
}
