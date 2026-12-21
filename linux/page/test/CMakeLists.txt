# The test of page_policy.h (task 410), a project of its own: it needs only
# Qt's Core and Test, not WebEngine, so CI builds it without the browser.
cmake_minimum_required(VERSION 3.16)
project(saqlume_page_test LANGUAGES CXX)
set(CMAKE_CXX_STANDARD 17)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_AUTOMOC ON)
find_package(Qt6 REQUIRED COMPONENTS Core Test)
add_executable(page_policy_test page_policy_test.cpp)
target_link_libraries(page_policy_test PRIVATE Qt6::Core Qt6::Test)
