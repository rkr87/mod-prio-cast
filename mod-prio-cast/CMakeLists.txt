# PrioCast — priority conditional spell casting for azerothcore-wotlk
#
# Install: copy this directory into <azerothcore>/modules/mod-prio-cast
# then re-run CMake and rebuild the worldserver. See README.md.

AC_ADD_SCRIPT("${CMAKE_CURRENT_LIST_DIR}/src/ConditionParser.cpp")
AC_ADD_SCRIPT("${CMAKE_CURRENT_LIST_DIR}/src/ConditionWireParser.cpp")
AC_ADD_SCRIPT("${CMAKE_CURRENT_LIST_DIR}/src/PrioCastConfig.cpp")
AC_ADD_SCRIPT("${CMAKE_CURRENT_LIST_DIR}/src/PrioCastStorage.cpp")
AC_ADD_SCRIPT("${CMAKE_CURRENT_LIST_DIR}/src/PrioCastUpload.cpp")
AC_ADD_SCRIPT("${CMAKE_CURRENT_LIST_DIR}/src/PrioCastCommands.cpp")
AC_ADD_SCRIPT("${CMAKE_CURRENT_LIST_DIR}/src/PrioCastProtocol.cpp")
AC_ADD_SCRIPT("${CMAKE_CURRENT_LIST_DIR}/src/PrioCastDebug.cpp")
AC_ADD_SCRIPT("${CMAKE_CURRENT_LIST_DIR}/src/PrioCastItemTrigger.cpp")
AC_ADD_SCRIPT("${CMAKE_CURRENT_LIST_DIR}/src/PrioCastHooks.cpp")
AC_ADD_SCRIPT("${CMAKE_CURRENT_LIST_DIR}/src/PrioCastWorld.cpp")
AC_ADD_SCRIPT("${CMAKE_CURRENT_LIST_DIR}/src/PrioCast.cpp")
AC_ADD_SCRIPT_LOADER("PrioCast" "${CMAKE_CURRENT_LIST_DIR}/src/loader.h")
