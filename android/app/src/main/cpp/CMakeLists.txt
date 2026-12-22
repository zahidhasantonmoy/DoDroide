cmake_minimum_required(VERSION 3.22.1)
project("dodroide_pty" C)

add_library(dodroide_pty SHARED pty.c)

find_library(log-lib log)
target_link_libraries(dodroide_pty ${log-lib})
