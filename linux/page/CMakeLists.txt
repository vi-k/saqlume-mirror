# saqlume-page, the pages of the html tabs on Linux (task 410). Built only
# when Qt 6 WebEngine is found (linux/CMakeLists.txt); the window without it
# opens html in the browser, as before.
set(CMAKE_AUTOMOC ON)
add_executable(saqlume-page main.cpp)
target_compile_features(saqlume-page PRIVATE cxx_std_17)
target_link_libraries(saqlume-page PRIVATE Qt6::Widgets Qt6::WebEngineWidgets)
set_target_properties(saqlume-page PROPERTIES RUNTIME_OUTPUT_DIRECTORY
  "${CMAKE_BINARY_DIR}/page")
