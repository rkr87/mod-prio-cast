// Chat adapter and debug-output policy for the rotation evaluator.
#include "PrioCastInternal.h"

#include "Chat.h"
#include "Player.h"

namespace PrioCast::Server
{
    void SendPrioCastSys(EvalContext const& ctx, std::string const& msg)
    {
        Player* player = ctx.player;
        ChatHandler handler(player->GetSession());
        // no suppression, by design — the log window keeps everything
        handler.SendSysMessage(("|cffffd100[PrioCast]|r " + msg).c_str());
    }

    // Row detail is the middle mode: entry-level outcomes and reasons, no atom trace.
    void DebugMsg(EvalContext const& ctx, std::string const& msg)
    {
        if (ctx.debugLevel < DEBUG_LEVEL_ROWS)
            return;
        SendPrioCastSys(ctx, msg);
    }

    // Error mode reports only candidate rows rejected after their conditions pass.
    void ErrorMsg(EvalContext const& ctx, std::string const& msg)
    {
        if (ctx.debugLevel == DEBUG_LEVEL_ERRORS)
            SendPrioCastSys(ctx, msg);
    }

    void CandidateRejectedMsg(EvalContext const& ctx, std::string const& msg)
    {
        ErrorMsg(ctx, msg);
        DebugMsg(ctx, msg);
    }

    // Casts, rows, and verbose modes include successful-cast lines; errors mode is rejection-only.
    void CastMsg(EvalContext const& ctx, std::string const& msg)
    {
        if (ctx.debugLevel >= DEBUG_LEVEL_CASTS && ctx.debugLevel != DEBUG_LEVEL_ERRORS)
            SendPrioCastSys(ctx, msg);
    }

    // Policy stops are visible in casts and errors modes as well as detailed modes.
    void PolicyDecisionMsg(EvalContext const& ctx, std::string const& msg)
    {
        if (ctx.debugLevel == DEBUG_LEVEL_ERRORS || ctx.debugLevel >= DEBUG_LEVEL_CASTS)
            SendPrioCastSys(ctx, msg);
    }

    void SystemMsg(Player* player, std::string const& msg)
    {
        ChatHandler(player->GetSession())
            .SendSysMessage(("|cffffd100[PrioCast]|r " + msg).c_str());
    }
} // namespace PrioCast::Server
