cmake_minimum_required(VERSION 3.14)
set(PROJECT_NAME "pdf_nativo")
project(${PROJECT_NAME} LANGUAGES CXX)
set(PLUGIN_NAME "pdf_nativo_plugin")

add_library(${PLUGIN_NAME} SHARED
  "pdf_nativo_plugin.cpp"
)
# Windows.Data.Pdf si usa con C++/WinRT, che richiede le eccezioni:
# non si applicano le impostazioni standard di Flutter (che le disattivano).
target_compile_features(${PLUGIN_NAME} PUBLIC cxx_std_20)
target_compile_options(${PLUGIN_NAME} PRIVATE /EHsc /bigobj /utf-8)
target_compile_definitions(${PLUGIN_NAME} PRIVATE FLUTTER_PLUGIN_IMPL _SILENCE_EXPERIMENTAL_COROUTINE_DEPRECATION_WARNINGS NOMINMAX WIN32_LEAN_AND_MEAN UNICODE _UNICODE)
set_target_properties(${PLUGIN_NAME} PROPERTIES CXX_VISIBILITY_PRESET hidden)
target_include_directories(${PLUGIN_NAME} INTERFACE "${CMAKE_CURRENT_SOURCE_DIR}/include")
target_link_libraries(${PLUGIN_NAME} PRIVATE flutter flutter_wrapper_plugin windowsapp comdlg32 gdi32)

set(pdf_nativo_bundled_libraries "" PARENT_SCOPE)
