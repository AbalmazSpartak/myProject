// Проверка без звука: библиотека подкладывается в Stream на симуляторе (DYLD_INSERT_LIBRARIES, см. Driver.swift), чтобы книги
// не читались вслух на весь Mac. Приложение ведёт себя как обычно — голос «звучит», слова подсвечиваются, — только громкость 0.
#import <AVFoundation/AVFoundation.h>
#import <objc/runtime.h>

/// Заменить метод: make получает прежнюю реализацию и возвращает блок с новой
static void replace(Class cls, SEL selector, id (^make)(IMP original)) {
    Method method = class_getInstanceMethod(cls, selector);
    if (method) method_setImplementation(method, imp_implementationWithBlock(make(method_getImplementation(method))));
}

__attribute__((constructor)) static void mute(void) {
    // Системный голос
    replace(AVSpeechSynthesizer.class, @selector(speakUtterance:), ^id(IMP original) {
        return ^(AVSpeechSynthesizer *me, AVSpeechUtterance *utterance) {
            utterance.volume = 0;
            ((void (*)(id, SEL, id))original)(me, @selector(speakUtterance:), utterance);
        };
    });
    // Нейроголоса и фоновые звуки: общая громкость движка — всегда 0
    replace(AVAudioMixerNode.class, @selector(setOutputVolume:), ^id(IMP original) {
        return ^(AVAudioMixerNode *me, float volume) {
            ((void (*)(id, SEL, float))original)(me, @selector(setOutputVolume:), 0);
        };
    });
    replace(AVAudioEngine.class, @selector(startAndReturnError:), ^id(IMP original) {
        return ^BOOL(AVAudioEngine *me, NSError **error) {
            if (!me.isInManualRenderingMode) me.mainMixerNode.outputVolume = 0;
            return ((BOOL (*)(id, SEL, NSError **))original)(me, @selector(startAndReturnError:), error);
        };
    });
    // Живой голос (LibriVox) и образцы голосов
    replace(AVPlayer.class, @selector(play), ^id(IMP original) {
        return ^(AVPlayer *me) {
            me.muted = YES;
            ((void (*)(id, SEL))original)(me, @selector(play));
        };
    });
    for (NSString *name in @[@"setRate:", @"playImmediatelyAtRate:"]) {
        SEL selector = NSSelectorFromString(name);
        replace(AVPlayer.class, selector, ^id(IMP original) {
            return ^(AVPlayer *me, float rate) {
                me.muted = YES;
                ((void (*)(id, SEL, float))original)(me, selector, rate);
            };
        });
    }
    replace(AVAudioPlayer.class, @selector(play), ^id(IMP original) {
        return ^BOOL(AVAudioPlayer *me) {
            me.volume = 0;
            return ((BOOL (*)(id, SEL))original)(me, @selector(play));
        };
    });
    NSLog(@"ui-check: звук выключен");
}
