# The pinned no-logging header omits the public RIME_DLL definition.
function(inkora_ios_rime_properties)
    if(TARGET rime-static)
        target_compile_definitions(rime-static PRIVATE RIME_DLL=)
    endif()
endfunction()
cmake_language(DEFER CALL inkora_ios_rime_properties)
