// Command data structures shared by server command handlers.
#pragma once

#include "Chat.h"
#include "CommandScript.h"

namespace PrioCast::Server
{
    using namespace Acore::ChatCommands;

    class PrioCastCommand : public CommandScript
    {
    public:
        PrioCastCommand();
        ChatCommandTable GetCommands() const override;
        static bool HandlePrioCastCommand(ChatHandler* handler, Tail args);
    };
}
