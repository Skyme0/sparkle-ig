#ifdef __cplusplus
extern "C" {
#endif
void MGInstallMessageSeenButtonHooksIfNeeded(void);
void MGInstallStorySeenButtonHooksIfNeeded(void);
void MGInstallStoryMentionsButtonHooksIfNeeded(void);
void MGInstallDirectVisualSeenButtonHooksIfNeeded(void);
#ifdef __cplusplus
}
#endif

void MGInstallSeenButtonHooksIfNeeded(void) {
    MGInstallMessageSeenButtonHooksIfNeeded();
    MGInstallStorySeenButtonHooksIfNeeded();
    MGInstallStoryMentionsButtonHooksIfNeeded();
    MGInstallDirectVisualSeenButtonHooksIfNeeded();
}
