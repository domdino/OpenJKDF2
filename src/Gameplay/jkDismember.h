#ifndef _JKDISMEMBER_H
#define _JKDISMEMBER_H

// Added (remaster): lightsaber dismemberment (g_dismember, docs/DECISIONS.md).
// A killing blow from the player's saber on an ordinary enemy (not a boss, not a droid) cuts off the
// head, arm, leg or upper body nearest the hit. The body loses that part (the engine's joint
// amputation flags, kept in saves) and the part becomes a short-lived physics object that keeps its
// pose, tumbles away, lands and lies there for a while. Works on rigid 1997 models (per node) and
// skinned HD models (per face, by the node each face mostly follows).

#include "types.h"

#ifdef __cplusplus
extern "C" {
#endif

void jkDismember_Startup(void);

// After the saber damaged pVictim at pHitPos: cut if the hit killed it and it qualifies.
// Returns 1 if a part was cut off.
int jkDismember_SaberHit(SithThing* pVictim, SithThing* pAttacker, const rdVector3* pHitPos, SithSector* pSector);

int jkDismember_CmdTest(stdDebugConsoleCmd* pCmd, const char* pArgStr); // cutlimb (testing)

#ifdef __cplusplus
}
#endif

#endif // _JKDISMEMBER_H
