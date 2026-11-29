#include "jkDismember.h"

#include <string.h>
#include <math.h>

#include "Primitives/rdModel3.h"
#include "Primitives/rdMatrix.h"
#include "Primitives/rdVector.h"
#include "Engine/rdPuppet.h"
#include "World/sithThing.h"
#include "World/jkPlayer.h"
#include "World/sithSoundClass.h"
#include "Engine/sithPhysics.h"
#include "Engine/sithCollision.h"
#include "Engine/sithIntersect.h"
#include "jk.h"
#include "Devices/sithConsole.h"
#include "World/sithWorld.h"

// Body part types on JK hierarchy nodes (the "type" column of a .3do's HIERARCHY NODES).
#define NODE_TORSO 0x01
#define NODE_LARM  0x02
#define NODE_RARM  0x04
#define NODE_HEAD  0x08
#define NODE_HIP   0x10
#define NODE_LLEG  0x20
#define NODE_RLEG  0x40
#define NODE_LIMB  (NODE_LARM | NODE_RARM | NODE_HEAD | NODE_LLEG | NODE_RLEG)

#define JKDISMEMBER_MAX_LIMBS (24)
#define JKDISMEMBER_LIFE_MS   (30000)
#define JKDISMEMBER_MAX_HEALTH (300.0)   // bosses have 500 and up; ordinary enemies 120 or less

typedef struct jkDismemberLimb
{
    SithThing* pThing;
    int signature;
    rdModel3* pModel;
    int numNodes;
    uint8_t show[RDPUPPET_MAX_NODES];
    rdMatrix34 aLocal[RDPUPPET_MAX_NODES];   // each node's pose relative to the limb thing, frozen at the cut
} jkDismemberLimb;

static jkDismemberLimb jkDismember_aLimbs[JKDISMEMBER_MAX_LIMBS];
static int jkDismember_nextSlot = 0;

static int jkDismember_Alive(jkDismemberLimb* pLimb)
{
    SithThing* t = pLimb->pThing;
    return t && t->type == SITH_THING_DEBRIS && t->signature == pLimb->signature
        && t->renderData.type == RD_THING_MODEL3 && t->renderData.model3 == pLimb->pModel;
}

// Draw hook (rdModel3.h): a severed limb keeps its pose and shows only its own part.
static const uint8_t* jkDismember_DrawHook(rdThing* pRd, const rdMatrix34* pPlacement)
{
    SithThing* t = pRd->pThing;
    if (!t || t->type != SITH_THING_DEBRIS || !pRd->paJointMatrices) return NULL;
    for (int i = 0; i < JKDISMEMBER_MAX_LIMBS; i++)
    {
        jkDismemberLimb* pLimb = &jkDismember_aLimbs[i];
        if (pLimb->pThing != t || !jkDismember_Alive(pLimb)) continue;
        for (int j = 0; j < pLimb->numNodes; j++)
            rdMatrix_Multiply34(&pRd->paJointMatrices[j], pPlacement, &pLimb->aLocal[j]);
        if (t->attach_flags)   // landed: stop tumbling
            rdVector_Zero3(&t->physicsParams.angularVelocity);
        return pLimb->show;
    }
    return NULL;
}

void jkDismember_Startup(void)
{
    memset(jkDismember_aLimbs, 0, sizeof(jkDismember_aLimbs));
    rdModel3_pDismemberHook = jkDismember_DrawHook;
}

static flex_t jkDismember_SegDist(const rdVector3* p, const rdVector3* a, const rdVector3* b)
{
    rdVector3 ab, ap, q;
    rdVector_Sub3(&ab, b, a);
    rdVector_Sub3(&ap, p, a);
    flex_t len2 = rdVector_Dot3(&ab, &ab);
    flex_t t = len2 > 0 ? rdVector_Dot3(&ap, &ab) / len2 : 0;
    if (t < 0) t = 0;
    if (t > 1) t = 1;
    rdVector_Scale3(&q, &ab, t);
    rdVector_Add3Acc(&q, a);
    return rdVector_Dist3(p, &q);
}

static int jkDismember_IsProp(const rdHierarchyNode* n)
{
    // weapons held in the hand are nodes of the arm too; never "cut" at one
    char lower[32];
    int i;
    for (i = 0; i < 31 && n->name[i]; i++) lower[i] = (char)((n->name[i] >= 'A' && n->name[i] <= 'Z') ? n->name[i] + 32 : n->name[i]);
    lower[i] = 0;
    return strstr(lower, "gun") || strstr(lower, "weapon") || strstr(lower, "saber") || strstr(lower, "dummy");
}

// Segment a node covers: from its joint to its first child of the same body part (or just the joint).
static const rdVector3* jkDismember_SegEnd(rdThing* pRd, rdHierarchyNode* n, int partMask)
{
    rdHierarchyNode* c = n->child;
    for (uint32_t k = 0; c && k < n->numChildren; k++, c = c->nextSibling)
        if ((c->type & partMask) && !jkDismember_IsProp(c))
            return &pRd->paJointMatrices[c->idx].scale;
    return &pRd->paJointMatrices[n->idx].scale;
}

static int jkDismember_forceWaist = 0;   // cutlimb torso

static rdHierarchyNode* jkDismember_PickNode(SithThing* pVictim, const rdVector3* pHit)
{
    rdThing* pRd = &pVictim->renderData;
    rdModel3* pModel = pRd->model3;
    rdHierarchyNode* best = NULL;
    rdHierarchyNode* bestLimb = NULL;
    flex_t bestD = 1e9, bestLimbD = 1e9;
    for (uint32_t i = 0; i < pModel->numHNodes; i++)
    {
        rdHierarchyNode* n = &pModel->aHierarchyNodes[i];
        if (jkDismember_IsProp(n) || !n->parent) continue;
        int isTorso = (n->type & NODE_TORSO) && n->parent && !(n->parent->type & NODE_TORSO);
        if (!(n->type & NODE_LIMB) && !isTorso) continue;
        const rdVector3* a = &pRd->paJointMatrices[n->idx].scale;
        const rdVector3* b = jkDismember_SegEnd(pRd, n, isTorso ? (NODE_TORSO | NODE_HEAD) : n->type);
        flex_t d = jkDismember_SegDist(pHit, a, b);
        if (d < bestD) { bestD = d; best = n; }
        if (!isTorso && d < bestLimbD) { bestLimbD = d; bestLimb = n; }
    }
    if (jkDismember_forceWaist) {
        for (uint32_t i = 0; i < pModel->numHNodes; i++) {
            rdHierarchyNode* n = &pModel->aHierarchyNodes[i];
            if ((n->type & NODE_TORSO) && n->parent && !(n->parent->type & NODE_TORSO)) return n;
        }
    }
    // Torso hits: sometimes cut through the waist, otherwise the limb nearest the hit.
    if (best && !(best->type & NODE_LIMB) && !jkDismember_forceWaist && _frand() >= 0.35)
        best = bestLimb;
    // The head comes off at the neck.
    while (best && (best->type & NODE_HEAD) && best->parent && (best->parent->type & NODE_HEAD))
        best = best->parent;
    return best;
}

static int jkDismember_InSubtree(rdHierarchyNode* n, rdHierarchyNode* root)
{
    for (; n; n = n->parent)
        if (n == root) return 1;
    return 0;
}

int jkDismember_SaberHit(SithThing* pVictim, SithThing* pAttacker, const rdVector3* pHitPos, SithSector* pSector)
{
    if (!jkPlayer_dismember || !pVictim || !pAttacker || sithNet_isMulti) return 0;
    if (pAttacker != sithPlayer_g_pLocalPlayerThing || pVictim == pAttacker) return 0;
    if (pVictim->type != SITH_THING_ACTOR && pVictim->type != SITH_THING_CORPSE) return 0;
    if (pVictim->actorParams.flags & (SITH_AF_DROID | SITH_AF_BOSS)) return 0;
    if (pVictim->actorParams.maxHealth > JKDISMEMBER_MAX_HEALTH) return 0;               // bosses
    if (pVictim->actorParams.health > 0.0 && !(pVictim->flags & SITH_TF_DEAD)) return 0;  // killing blows only
    rdThing* pRd = &pVictim->renderData;
    rdModel3* pModel = pRd->model3;
    if (pRd->type != RD_THING_MODEL3 || !pModel || !pRd->paJointMatrices || !pRd->paJointAmputationFlags) return 0;
    if (pModel->numHNodes > RDPUPPET_MAX_NODES || pModel->numHNodes < 4) return 0;
    for (uint32_t i = 0; i < pModel->numHNodes; i++) {                               // one cut per body
        rdHierarchyNode* n = &pModel->aHierarchyNodes[i];                             // (dying actors drop their
        if (pRd->paJointAmputationFlags[n->idx] && !jkDismember_IsProp(n)             //  gun by amputating its node)
            && (n->type & (NODE_LIMB | NODE_TORSO))) return 0;
    }
    if (!rdModel3_pDismemberHook) jkDismember_Startup();

    rdMatrix34 placement = pVictim->orient;
    placement.scale = pVictim->position;
    rdPuppet_BuildJointMatrices(pRd, &placement);

    rdHierarchyNode* cut = jkDismember_PickNode(pVictim, pHitPos);
    if (!cut) return 0;

    // The flying part: same model, only the cut subtree shown, pose frozen as it is now.
    jkDismemberLimb* pLimb = &jkDismember_aLimbs[jkDismember_nextSlot];
    jkDismember_nextSlot = (jkDismember_nextSlot + 1) % JKDISMEMBER_MAX_LIMBS;
    if (jkDismember_Alive(pLimb)) sithThing_DestroyThing(pLimb->pThing);   // oldest goes
    memset(pLimb, 0, sizeof(*pLimb));

    rdVector3 centre = {0, 0, 0};
    int count = 0;
    flex_t extent = 0;
    for (uint32_t i = 0; i < pModel->numHNodes; i++) {
        rdHierarchyNode* n = &pModel->aHierarchyNodes[i];
        if (!jkDismember_InSubtree(n, cut) || jkDismember_IsProp(n)) continue;
        rdVector_Add3Acc(&centre, &pRd->paJointMatrices[n->idx].scale);
        count++;
    }
    rdVector_Scale3Acc(&centre, 1.0 / (count ? count : 1));
    for (uint32_t i = 0; i < pModel->numHNodes; i++) {
        rdHierarchyNode* n = &pModel->aHierarchyNodes[i];
        if (!jkDismember_InSubtree(n, cut)) continue;
        flex_t d = rdVector_Dist3(&centre, &pRd->paJointMatrices[n->idx].scale);
        if (d > extent) extent = d;
    }

    // Never start below the floor the body stands on (a part posed through the floor would fall forever).
    {
        flex_t h = pVictim->physicsParams.height > 0 ? pVictim->physicsParams.height : pVictim->moveSize;
        flex_t floorZ = pVictim->position.z - h;
        if (centre.z < floorZ + 0.03) centre.z = floorZ + 0.03;
    }
    SithThing* pLimbThing = sithThing_Create(SITH_THING_DEBRIS);
    if (!pLimbThing) return 0;
    pLimbThing->type = SITH_THING_DEBRIS;
    pLimbThing->moveType = SITH_MT_PHYSICS;
    pLimbThing->collide = SITH_COLLIDE_SPHERE;
    flex_t radius = extent * 0.35;
    if (radius < 0.008) radius = 0.008;
    if (radius > 0.025) radius = 0.025;
    pLimbThing->collideSize = radius;
    pLimbThing->moveSize = radius;
    pLimbThing->msecLifeLeft = JKDISMEMBER_LIFE_MS;
    pLimbThing->physicsParams.flags = SITH_PF_USEGRAVITY | SITH_PF_FLOORSTICK | SITH_PF_NOTHRUST;
    pLimbThing->physicsParams.mass = 10.0;
    pLimbThing->physicsParams.airDrag = 0.3;
    pLimbThing->physicsParams.surfDrag = 4.0;
    pLimbThing->physicsParams.staticDrag = 0.3;
    pLimbThing->physicsParams.height = radius;
    pLimbThing->physicsParams.buoyancy = 0.5;
    pLimbThing->physicsParams.maxRotationVelocity = 900.0;
    sithThing_SetThingModel(pLimbThing, pModel);
    pLimbThing->renderData.desiredGeoMode = pRd->desiredGeoMode;
    pLimbThing->renderData.desiredLightMode = pRd->desiredLightMode;
    pLimbThing->renderData.desiredTexMode = pRd->desiredTexMode;
    pLimbThing->renderData.curGeoMode = pRd->curGeoMode;
    pLimbThing->renderData.curLightMode = pRd->curLightMode;
    pLimbThing->renderData.curTexMode = pRd->curTexMode;
    pLimbThing->renderData.geosetSelect = pRd->geosetSelect;

    // The room the part starts in: trace from the body to it; if that fails, start at the body.
    SithSector* pLimbSector = pVictim->sector ? pVictim->sector : pSector;
    SithSector* pFound = sithCollision_FindSectorInRadius(pLimbSector, &pVictim->position, &centre, 0.0);
    if (pFound && sithIntersect_IsSphereInSector(&centre, 0.0, pFound))
        pLimbSector = pFound;
    else
        centre = pVictim->position;
    rdMatrix34 limbPlacement = pVictim->orient;
    rdVector_Zero3(&limbPlacement.scale);
    sithThing_SetPositionAndOrient(pLimbThing, &centre, &limbPlacement);
    limbPlacement.scale = centre;
    rdMatrix34 inv;
    rdMatrix_InvertOrtho34(&inv, &limbPlacement);
    pLimb->numNodes = (int)pModel->numHNodes;
    for (uint32_t i = 0; i < pModel->numHNodes; i++) {
        rdHierarchyNode* n = &pModel->aHierarchyNodes[i];
        rdMatrix_Multiply34(&pLimb->aLocal[n->idx], &inv, &pRd->paJointMatrices[n->idx]);
        // only the cut part, minus anything the game already took off the body (a dropped gun)
        int show = jkDismember_InSubtree(n, cut);
        for (rdHierarchyNode* p = n; show && p && p != cut; p = p->parent)
            if (pRd->paJointAmputationFlags[p->idx]) show = 0;
        pLimb->show[n->idx] = (uint8_t)show;
    }

    // Away from the swing and up, tumbling.
    rdVector3 away;
    rdVector_Sub3(&away, &centre, &pAttacker->position);
    away.z = 0;
    if (rdVector_Normalize3Acc(&away) <= 0) away = pAttacker->orient.lvec;
    pLimbThing->physicsParams.vel.x = away.x * (0.3 + 0.15 * _frand());
    pLimbThing->physicsParams.vel.y = away.y * (0.3 + 0.15 * _frand());
    pLimbThing->physicsParams.vel.z = 0.6 + 0.2 * _frand();     // JK gravity is about 4 units/s^2: about half a metre up
    pLimbThing->physicsParams.angularVelocity.x = (_frand() - 0.5) * 900.0;
    pLimbThing->physicsParams.angularVelocity.y = (_frand() - 0.5) * 900.0;
    pLimbThing->physicsParams.angularVelocity.z = (_frand() - 0.5) * 600.0;
    pLimbThing->pParent = pVictim;   // don't bounce off the body it came from
    pLimbThing->parentSignature = pVictim->signature;

    sithThing_EnterSector(pLimbThing, pLimbSector, 1, 0);
    sithThing_Initialize(pLimbThing);
    if (pLimbThing->attach_flags) sithThing_DetachThing(pLimbThing);   // fly first, land later

    pLimb->pThing = pLimbThing;
    pLimb->signature = pLimbThing->signature;
    pLimb->pModel = pModel;

    // Last: the body loses the part (and keeps losing it after a save and reload).
    pRd->paJointAmputationFlags[cut->idx] = 1;
    return 1;
}

// Test command: "cutlimb head|larm|rarm|lleg|rleg|torso" puts the nearest ordinary enemy in front of
// the player and kills it with a saber cut at that part, as the saber would.
int jkDismember_CmdTest(stdDebugConsoleCmd* pCmd, const char* pArgStr)
{
    SithThing* pPlayer = sithPlayer_g_pLocalPlayerThing;
    if (!pPlayer || sithNet_isMulti || !sithWorld_g_pCurrentWorld) return 1;
    int part = NODE_HEAD;
    if (pArgStr) {
        if (strstr(pArgStr, "larm")) part = NODE_LARM;
        else if (strstr(pArgStr, "rarm")) part = NODE_RARM;
        else if (strstr(pArgStr, "lleg")) part = NODE_LLEG;
        else if (strstr(pArgStr, "rleg")) part = NODE_RLEG;
        else if (strstr(pArgStr, "torso")) part = NODE_TORSO;
    }
    SithThing* pVictim = NULL;
    flex_t bestD = 1e9;
    for (int i = 0; i <= sithWorld_g_pCurrentWorld->numThings; i++) {
        SithThing* t = &sithWorld_g_pCurrentWorld->aThings[i];
        if (t->type != SITH_THING_ACTOR || (t->flags & (SITH_TF_DEAD | SITH_TF_DESTROYED))) continue;
        if (t->actorParams.flags & (SITH_AF_DROID | SITH_AF_BOSS)) continue;
        if (t->actorParams.maxHealth > JKDISMEMBER_MAX_HEALTH || t->renderData.type != RD_THING_MODEL3) continue;
        flex_t d = rdVector_Dist3(&t->position, &pPlayer->position);
        if (d < bestD) { bestD = d; pVictim = t; }
    }
    if (!pVictim) { sithConsole_PrintString("cutlimb: no enemy"); return 1; }

    // In front of the player, facing him.
    rdVector3 pos = pPlayer->position;
    rdVector3 fwd = pPlayer->orient.lvec;
    fwd.z = 0;
    rdVector_Normalize3Acc(&fwd);
    pos.x += fwd.x * 0.3;
    pos.y += fwd.y * 0.3;
    rdMatrix34 orient = pPlayer->orient;
    rdVector_Neg3Acc(&orient.lvec);
    rdVector_Neg3Acc(&orient.rvec);
    rdVector_Zero3(&orient.scale);
    sithThing_ExitSector(pVictim);
    sithThing_SetPositionAndOrient(pVictim, &pos, &orient);
    sithThing_EnterSector(pVictim, pPlayer->sector, 1, 0);
    sithPhysics_FindFloor(pVictim, 1);

    rdThing* pRd = &pVictim->renderData;
    rdMatrix34 placement = pVictim->orient;
    placement.scale = pVictim->position;
    rdPuppet_BuildJointMatrices(pRd, &placement);
    rdVector3 hit = pVictim->position;
    rdModel3* pModel = pRd->model3;
    for (uint32_t i = 0; i < pModel->numHNodes; i++) {
        rdHierarchyNode* n = &pModel->aHierarchyNodes[i];
        if (!(n->type & part) || jkDismember_IsProp(n) || !n->parent || (n->parent->type & part)) continue;
        const rdVector3* a = &pRd->paJointMatrices[n->idx].scale;
        const rdVector3* b = jkDismember_SegEnd(pRd, n, part == NODE_TORSO ? (NODE_TORSO | NODE_HEAD) : part);
        hit.x = (a->x + b->x) * 0.5; hit.y = (a->y + b->y) * 0.5; hit.z = (a->z + b->z) * 0.5;
        break;
    }
    sithThing_DamageThing(pVictim, pPlayer, 1000.0, SITH_DAMAGE_SABER);
    jkDismember_forceWaist = (part == NODE_TORSO);
    int ok = jkDismember_SaberHit(pVictim, pPlayer, &hit, pPlayer->sector);
    jkDismember_forceWaist = 0;
    sithConsole_PrintString(ok ? "cutlimb: cut" : "cutlimb: no cut");
    return 1;
}
