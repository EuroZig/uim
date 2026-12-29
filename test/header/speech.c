/* A shell in C on the header of speech_machine.zig: it compiles with every warning as an error,
 * so the words that take the language and the platform stay usable from C. */
#include "speech.h"

int speech_shell_main(void);
int speech_shell_main(void) {
    const sp_Language language = SP_Language_german;
    const sp_Platform platform = SP_Platform_phone;
    const char *open = sp_text(language, platform, SP_TEXT_open);
    const char *turn = sp_Turn_text(language, platform, SP_Turn_next);
    const char *find = sp_Find_placeholder(language, platform, SP_Find_query);
    const char *failed = sp_failed_text(language, platform, SP_FAILED_LOOP);
    return sp_speech(language, platform) == 3 && open && turn && find && failed ? 0 : 1;
}
