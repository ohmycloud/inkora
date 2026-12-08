# Apply Android packaging properties without modifying the pinned Rime source.
function(inkora_android_rime_properties)
    if(TARGET rime)
        # The pinned no-logging header omits rime_api.h. On ELF its export
        # annotation is empty; provide that same definition for internal classes.
        target_compile_definitions(rime PRIVATE RIME_DLL=)
        set_target_properties(rime PROPERTIES VERSION "" SOVERSION ""
            BUILD_RPATH "" INSTALL_RPATH "" SKIP_BUILD_RPATH TRUE)
    endif()
endfunction()
cmake_language(DEFER CALL inkora_android_rime_properties)
