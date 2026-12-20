/*
**	Command & Conquer Generals Zero Hour(tm)
**	Copyright 2026 Generals Hypersonic
**
**	This program is free software: you can redistribute it and/or modify
**	it under the terms of the GNU General Public License as published by
**	the Free Software Foundation, either version 3 of the License, or
**	(at your option) any later version.
**
**	This program is distributed in the hope that it will be useful,
**	but WITHOUT ANY WARRANTY; without even the implied warranty of
**	MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
**	GNU General Public License for more details.
**
**	You should have received a copy of the GNU General Public License
**	along with this program.  If not, see <http://www.gnu.org/licenses/>.
*/

// FILE: MissileLaunchSiteUpdate.h //////////////////////////////////////////////////////////////
// Desc:   Hypersonic @feature Ballistic Missile Facility launch sites (Generals Hypersonic IRAN_DESIGN 3, 7, 7b,
//         D-014, D-031, D-040): a magazine plus a fixed number of launch sites that hold one missile each,
//         hidden inside the facility. Two kinds, both by INI numbers:
//
//         * TEL bays: a launch spawns the TEL (a unit) at its door bone, drives it to its pad bone (ExitTime),
//           erects the missile (PrepareTime, the TEL's turret pitches up), holds a random LaunchHoldMin..Max
//           (D-084), ignites (LaunchTime), fires the TEL's PRIMARY weapon at the target, stays on the pad for
//           PostLaunchHold (D-084) and drives back in (ReturnTime), where the TEL is removed and reloads
//           from the magazine (LoadTime). A TEL killed outside is lost with its missile; the bay gets a new TEL
//           after RegenerateTime.
//         * Silo gates (no PadBone): the gate object appears at the bone while the gate is open (ExitTime), the
//           missile fires after LaunchTime and the gate closes (ReturnTime). The gate object can be shot only
//           then; killing it loses the missile and the silo needs RegenerateTime.
//           Hypersonic @feature (D-199): the gate object shows DOOR_1_OPENING while its gate opens (after any D-189
//           delay) and stays open, DOOR_1_CLOSING while it closes; SiteCoverSubObject = <prefix> names the facility's
//           own closed gate meshes (<prefix>01..), hidden while the gate object is out or the silo regenerates.
//
//         Purchases come from the facility's ProductionUpdate (MunitionMagazineInterface, as the drone magazine),
//         launches from MunitionLaunchPower. LaunchGap is the facility-wide minimum time between two launches of
//         this module. Everything inside is lost with the facility; launchers outside are killed with it.
//         ComputerRestockReserve lets a computer player buy missiles here while it keeps that much money.
//         Hypersonic @feature D-296 / D-297: DoorObject / DoorBone / DoorRubbleObject give every site an entrance object
//         that enemies can destroy (LaunchDoors below; D-297: open arched TEL entrances, silo gates). A destroyed
//         entrance becomes rubble that rebuilds itself (its own healing) and can be attacked; the site neither loads nor
//         starts a sortie until the rubble is back at full health, then a fresh entrance replaces it. A TEL already out
//         fires as ordered and then waits on its pad (PHASE_WAIT_DOOR) until it can drive back in. A silo's entrance is
//         its closed gate: it is taken away while the gate object stands in for it (sortie) and while a lost gate is
//         rebuilt, and SiteCoverSubObject is hidden while the entrance object draws the gate.
//         Hypersonic @feature D-296 option A: no unit picks a door on its own (isLaunchDoor: auto-acquire, guard, hunt,
//         attack-move, computer-player and script target scans); a unit ordered onto a door it cannot hit from outside
//         the facility's footprint attacks the facility instead (getLaunchDoorAttackTarget).
//         D-251: PlayerSalvoGap spaces actual human-player lift-offs across this facility's opted-in modules,
//         after normal preparation/holds. Orders remain available; computer players keep their existing salvos.
//
//         Hypersonic @feature cook-off (D-142): Munition = <stored> <launcher> [<cook-off weapon>]. A missile lost on its
//         launcher (TEL or silo gate killed while it still carries the missile, also when the facility dies and takes
//         it along) detonates the cook-off weapon at the launcher with CookOffChance (one logic-random roll per missile).
//         Missiles inside the facility, or a launcher removed silently (sold), never cook off.
//         Hypersonic @feature target reveal (D-143, D-213): every launch order creates TargetRevealObject (an invisible
//         vision object) at its aim point for the facility's player; the missile takes it over when it leaves the
//         launcher and ends it TargetRevealLinger after it lands or is shot down (MissileAIUpdate::setTargetReveal). A
//         launch that never fires (launcher lost, missile brought back) ends it TargetRevealLinger after that.
///////////////////////////////////////////////////////////////////////////////////////////////////

#pragma once

// INCLUDES ///////////////////////////////////////////////////////////////////////////////////////
#include "Common/SimulationValue.h"	// GeneralsX (D-310): INI durations/rates hold both logic rates
#include "GameLogic/Module/DieModule.h"
#include "GameLogic/Module/MunitionMagazineUpdate.h"
#include "GameLogic/Module/UpdateModule.h"

// FORWARD REFERENCES /////////////////////////////////////////////////////////////////////////////
class Object;
class Thing;
class ThingTemplate;
class WeaponTemplate;
class Player;
class Xfer;

//-------------------------------------------------------------------------------------------------
/** Hypersonic @feature D-296 destroyable launch doors, D-297 entrances and rubble (Generals Hypersonic): every launch
	* site of a facility (TEL exit, silo) has an entrance object (DoorObject) on the facility's bone <DoorBone><NN> (its
	* position on the ground, the bone's heading), owned by the facility's player, created once the facility is complete.
	* A standing entrance, damaged or not, leaves its site open (it heals itself, INI). Destroyed, a rubble object
	* (DoorRubbleObject, attackable, starting low and healing itself, INI) takes its place and the site is blocked (no
	* launch, no load). Rubble destroyed is replaced by fresh rubble (the rebuild starts over); rubble at full health is
	* replaced by a fresh entrance and the site opens again. Nothing stored or loaded is lost. Entrances and rubble leave
	* silently with the facility (killed, sold or removed). The launch module may take an entrance away for a while (a
	* silo's gate object stands in for it during a sortie): its damage is kept. */
//-------------------------------------------------------------------------------------------------
struct LaunchDoorSettings
{
	AsciiString	m_object;				///< DoorObject: the entrance's object template (empty: no entrances)
	AsciiString	m_rubble;				///< DoorRubbleObject (D-297): the rubble of a destroyed entrance; the site opens again
															///< when it reaches full health (it must heal itself)
	AsciiString	m_bone;					///< DoorBone: bone prefix, numbered 01.. like the launch sites

	Bool isUsed() const { return m_object.isNotEmpty() && m_rubble.isNotEmpty() && m_bone.isNotEmpty(); }
};

class LaunchDoors
{
public:
	void init( Int count );
	Bool isBlocked( Int index ) const;							///< its entrance is destroyed and the rubble not yet rebuilt
	Bool hasDoor( Int index ) const;								///< an intact entrance object stands there
	Bool isDoor( ObjectID id ) const;								///< Hypersonic @feature D-296 option A: one of these entrances or rubble
	UnsignedInt getCreatedFrame( Int index ) const;	///< when that entrance object was created (drawing only; 0 after a load)
	/// create, notice destroyed, rubble rebuilt / destroyed; 'wanted' (nullptr: all) says which sites should show their
	/// entrance now
	void update( Object *facility, const LaunchDoorSettings &settings, const std::vector<Int> *wanted );
	void removeAll();																///< entrances and rubble leave silently
	void onCapture( Player *newOwner );
	void xfer( Xfer *xfer, XferVersion version );		///< version: the launch module's (4: D-296, 5: D-297)

private:
	struct Door
	{
		ObjectID		m_doorID;				///< the intact entrance object (INVALID_ID: none)
		ObjectID		m_rubbleID;			///< Hypersonic @feature D-297: the rubble object while blocked
		Bool				m_blocked;			///< Hypersonic @feature D-297: destroyed, the site waits for its rubble to reach full health
		Real				m_damage;				///< damage of an entrance taken away for a while, put back on its next one
		UnsignedInt	m_createdFrame;	///< drawing only, not saved
		Door() : m_doorID( INVALID_ID ), m_rubbleID( INVALID_ID ), m_blocked( FALSE ), m_damage( 0.0f ), m_createdFrame( 0 ) {}
	};
	std::vector<Door>	m_doors;
};

/** Hypersonic @feature D-296 option A: the Missile Facility whose launch site made this door object (nullptr: obj is no
	* launch door). Logic only, deterministic. */
Object *getLaunchDoorFacility( const Object *obj );
inline Bool isLaunchDoor( const Object *obj ) { return getLaunchDoorFacility( obj ) != nullptr; }

/** Hypersonic @feature D-296 option A: what an attack order on 'victim' really attacks. A launch door stands inside its
	* facility's footprint: an attacker whose ground weapons cannot reach it from outside the footprint (contact or
	* suicide weapons, short range) attacks the facility instead. Aircraft and units inside a container keep the door.
	* Any other victim is returned unchanged. */
Object *getLaunchDoorAttackTarget( const Object *attacker, Object *victim );

//-------------------------------------------------------------------------------------------------
class MissileLaunchSiteUpdateModuleData : public UpdateModuleData
{
public:

	MissileLaunchSiteUpdateModuleData();

	static void buildFieldParse(MultiIniFieldParse& p);
	static void parseMunition( INI *ini, void *instance, void *store, const void *userData );

	Int													m_capacity;						///< missiles in the magazine (loaded sites not counted)
	std::vector<AsciiString>		m_munitionNames;			///< stored object types (Munition, first token)
	std::vector<AsciiString>		m_launcherNames;			///< the launcher object for each munition (second token)
	std::vector<AsciiString>		m_cookOffWeaponNames;	///< Hypersonic @feature D-142: optional third token (empty: none)
	Real												m_cookOffChance;			///< Hypersonic @feature D-142: chance a lost missile detonates (0..1)
	AsciiString									m_targetRevealName;		///< Hypersonic @feature D-143: vision object at the aim point (empty: none)
	SimulationFrameValue<UnsignedInt>									m_targetRevealLingerFrames;	///< Hypersonic @feature D-143: it stays this long after the missile
	Int													m_siteCount;					///< launch sites (TEL bays, silo gates)
	AsciiString									m_exitBone;						///< bone prefix, numbered 01..: TEL door / silo gate
	AsciiString									m_padBone;						///< bone prefix of the TEL pads; empty for silo gates
	SimulationFrameValue<UnsignedInt>									m_exitFrames;					///< door to pad / gate opening
	SimulationFrameValue<UnsignedInt>									m_prepareFrames;			///< erect + fuel/align
	SimulationFrameValue<UnsignedInt>									m_launchFrames;				///< ignition + launch; the missile fires at the end
	SimulationFrameValue<UnsignedInt>									m_launchHoldMinFrames;	///< Hypersonic @feature D-084: random hold on the pad before ignition, min
	SimulationFrameValue<UnsignedInt>									m_launchHoldMaxFrames;	///< Hypersonic @feature D-084: ... and max (0/0: no hold)
	SimulationFrameValue<UnsignedInt>									m_postLaunchFrames;		///< Hypersonic @feature D-084: hold on the pad after the missile fires
	SimulationFrameValue<UnsignedInt>									m_returnFrames;				///< pad to door / gate closing
	SimulationFrameValue<UnsignedInt>									m_loadFrames;					///< reload one site from the magazine
	SimulationFrameValue<UnsignedInt>									m_regenerateFrames;		///< a lost TEL / gate is replaced after this
	SimulationFrameValue<UnsignedInt>									m_launchGapFrames;		///< facility-wide minimum time between launches
	SimulationFrameValue<UnsignedInt> m_playerSalvoGapFrames;	///< D-251: human lift-off gap; 0 keeps legacy behavior
	Int													m_computerRestockReserve;	///< computer players buy while money >= cost + this (-1: never)
	AsciiString									m_siteCoverSubObject;	///< Hypersonic @feature D-199: facility sub-object prefix (01..) hidden while a silo's gate object is out
	LaunchDoorSettings					m_doors;							///< Hypersonic @feature D-296 / D-297: one entrance per site
};

//-------------------------------------------------------------------------------------------------
class MissileLaunchSiteUpdate : public UpdateModule, public MunitionMagazineInterface, public DieModuleInterface
{

	MEMORY_POOL_GLUE_WITH_USERLOOKUP_CREATE( MissileLaunchSiteUpdate, "MissileLaunchSiteUpdate" )
	MAKE_STANDARD_MODULE_MACRO_WITH_MODULE_DATA( MissileLaunchSiteUpdate, MissileLaunchSiteUpdateModuleData )

public:

	MissileLaunchSiteUpdate( Thing *thing, const ModuleData* moduleData );
	// virtual destructor prototype provided by memory pool declaration

	static Int getInterfaceMask() { return UpdateModule::getInterfaceMask() | (MODULEINTERFACE_DIE); }

	// BehaviorModule
	virtual DieModuleInterface* getDie() override { return this; }
	virtual MunitionMagazineInterface* getMunitionMagazineInterface() override { return this; }

	virtual UpdateSleepTime update() override;
	virtual void onDie( const DamageInfo *damageInfo ) override;
	virtual void onDelete() override;
	virtual void onCapture( Player *oldOwner, Player *newOwner ) override;

	// MunitionMagazineInterface
	virtual Bool storesMunition( const ThingTemplate *munition ) const override;
	virtual Int getCapacity() const override;
	virtual Int getMunitionSize( const ThingTemplate * /*munition*/ ) const override { return 1; }
	virtual Int getStoredCount( const ThingTemplate *munition ) const override;
	virtual Int getStoredSize() const override { return (Int)m_magazine.size(); }
	virtual void addMunition( const ThingTemplate *munition ) override;
	virtual Int getLauncherCount( const ThingTemplate * /*munition*/ ) const override { return (Int)m_sites.size(); }	///< every site takes every type
	virtual Int getLoadedCount( const ThingTemplate *munition, Bool readyOnly ) const override;
	virtual Bool getNextLoad( const ThingTemplate *munition, UnsignedInt *finishFrame, Real *fractionDone ) const override;
	virtual Bool canLaunchAt( const ThingTemplate *munition, const Coord3D *pos ) const override;
	virtual Real getMinimumRangeRefusal( const ThingTemplate *munition, const Coord3D *pos ) const override;	///< Hypersonic @feature (D-312)
	virtual Bool launchMunition( const ThingTemplate *munition, Object *target, const Coord3D *pos ) override;
	virtual UnsignedInt getLaunchGapReadyFrame( UnsignedInt *gapFrames ) const override;
	virtual const WeaponTemplate *getMunitionWeapon( const ThingTemplate *munition ) const override;	///< Hypersonic @feature D-110
	virtual Int getPendingLaunches( ObjectID *targets, Coord3D *positions, const ThingTemplate **munitions, Int max ) const;	///< Hypersonic @feature D-110
	virtual void setNextLaunchDelay( UnsignedInt frames ) override { m_nextLaunchDelay = frames; }	///< Hypersonic @feature D-189

	Bool isLaunchDoorOf( ObjectID id ) const { return m_doors.isDoor( id ); }	///< Hypersonic @feature D-296 option A

private:

	enum SiteState
	{
		SITE_EMPTY = 0,			///< inside, no missile
		SITE_LOADING,				///< inside, a missile is being loaded from the magazine
		SITE_LOADED,				///< inside, ready to launch
		SITE_SORTIE,				///< the launcher is out (TEL on its way / gate open)
		SITE_REGENERATING		///< the launcher was lost; a new one is on its way
	};

	enum SortiePhase
	{
		PHASE_EXIT = 0,			///< door to pad / gate opening
		PHASE_PREPARE,			///< erect + fuel/align
		PHASE_LAUNCH,				///< ignition; fires at the end
		PHASE_RETURN,				///< pad to door / gate closing
		PHASE_HOLD,					///< Hypersonic @feature D-084: erected, random wait before ignition (appended: saved values stay valid)
		PHASE_POST_LAUNCH,	///< Hypersonic @feature D-084: fired, still erected on the pad before the return
		PHASE_WAIT_DOOR			///< Hypersonic @feature D-296: a TEL waits on its pad while its entrance is rubble
	};

	struct Site
	{
		Int										m_state;				///< SiteState
		Int										m_phase;				///< SortiePhase while SITE_SORTIE
		const ThingTemplate*	m_munition;			///< loading / loaded / carried; nullptr once fired
		UnsignedInt						m_framesLeft;		///< of the load, regeneration or sortie phase
		ObjectID							m_launcherID;		///< the TEL / gate object while out
		ObjectID							m_targetID;			///< target object, if the launch named one
		Coord3D								m_targetPos;		///< target position at the launch order
		ObjectID							m_revealID;			///< Hypersonic @feature D-213: target reveal from the order until the missile takes it
	};

	Int findMunitionIndex( const ThingTemplate *munition ) const;
	const WeaponTemplate *getLaunchWeapon( Int munitionIndex ) const;
	Bool getSitePositions( Int site, Coord3D *exitPos, Coord3D *padPos, Real *angle ) const;
	Bool isSiteInRange( Int site, Int munitionIndex, const Coord3D *pos ) const;
	void updateSortie( Int site );
	void startPhase( Site &site, Int phase );
	void fireMissile( Site &site, Object *launcher );
	UnsignedInt getPlayerSalvoReadyFrame() const;	///< D-251: latest lift-off gap end across opted-in sibling modules
	void placeLauncher( Object *launcher, Int site, Real fraction ) const;
	void restockForComputer();
	void killOutsideLaunchers( Bool silently );
	Real getLauncherFraction( const Site &site ) const;	///< where placeLauncher puts it this phase (exit 0 .. pad 1)
	void cookOff( const ThingTemplate *munition, const Coord3D *pos );	///< Hypersonic @feature D-142
	ObjectID createTargetReveal( const Coord3D *pos, const ThingTemplate *munition );	///< Hypersonic @feature D-143, D-213
	void handTargetReveal( Site &site, ObjectID projectileID, const Coord3D *aim );	///< Hypersonic @feature D-213
	void endSiteReveal( Site &site );	///< Hypersonic @feature D-213
	void updateGateLook( const Site &site, Object *launcher ) const;	///< Hypersonic @feature D-199
	void updateSiteCovers();	///< Hypersonic @feature D-199
	void xferState( Xfer *xfer, XferVersion version );

	std::vector<const ThingTemplate*>	m_munitions;	///< resolved m_munitionNames
	std::vector<const ThingTemplate*>	m_launchers;	///< resolved m_launcherNames, same order
	std::vector<const WeaponTemplate*>	m_cookOffWeapons;	///< Hypersonic @feature D-142: resolved m_cookOffWeaponNames, same order
	std::vector<const ThingTemplate*>	m_magazine;		///< stored missiles, oldest purchase first
	std::vector<Site>									m_sites;
	UnsignedInt												m_nextLaunchFrame;	///< the facility-wide launch gap ends here
	UnsignedInt												m_nextRestockFrame;	///< computer restock: next check
	Int																m_restockIndex;			///< computer restock: next munition to buy
	UnsignedInt												m_nextLaunchDelay;	///< Hypersonic @feature D-189: extra exit wait of the next launch (transient: set and used in one call)
	UnsignedInt m_nextPlayerSalvoFrame;	///< D-251: gap after this module's last human lift-off (saved)
	std::vector<Int>									m_siteCoverHidden;	///< Hypersonic @feature D-199: cover shown (0) / hidden (1) / not applied yet (-1); drawing only, not saved
	std::vector<UnsignedInt>					m_siteSortieFrame;	///< Hypersonic @feature D-199: frame each site's gate object was created (drawing only, not saved; 0 after a load)
	LaunchDoors												m_doors;						///< Hypersonic @feature D-296: one per site
};
