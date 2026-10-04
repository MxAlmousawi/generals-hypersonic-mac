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

// FILE: HypersonicScenario.h ///////////////////////////////////////////////////////////////////
// Desc:   Hypersonic @feature Dev test harness (Generals Hypersonic D-049). Only exists when the game is started
//         with -hypersonicScenario <scenario file> <output folder>: it starts a skirmish on the flat test map
//         (Iran = local player, one enemy of a chosen faction, no AI, no scripts, no victory check), then runs the
//         scenario file: setup (money, sciences, upgrades, objects, magazines), timed actions, camera keyframes,
//         screenshots and a CSV log of object values, and quits after its duration. Without the flag
//         TheHypersonicScenario stays null and nothing here runs.
//         Hypersonic @feature (D-071 AI battle harness) AIBattle = <Iran difficulty> <Enemy difficulty>: instead, Iran and
//         the enemy are both skirmish AI players with their normal start and scripts on a stock map, the local player
//         only observes, the victory check runs, and the game quits when one side is defeated (result.txt, battle.csv).
///////////////////////////////////////////////////////////////////////////////////////////////////

#pragma once

#include "Common/AsciiString.h"
#include "Common/GameType.h"

#include <map>
#include <stdio.h>
#include <vector>

class Object;
class Player;

//-------------------------------------------------------------------------------------------------
class HypersonicScenario
{
public:

	HypersonicScenario();
	~HypersonicScenario();

	void startGame();					///< client: read the scenario file and start the skirmish (after the intro)
	void onGameStarted();			///< logic: end of GameLogic::startNewGame: players, scripts, setup commands
	void logicUpdate();				///< logic: end of each GameLogic::update: timed commands, log
	void clientUpdate();			///< client: start of each GameClient::update: UI, camera, screenshots, quit

	Bool isInstantLoad() const { return m_instantLoad; }
	Bool isAIBattle() const { return m_aiBattle; }	///< Hypersonic @feature (D-071 AI battle harness) a normal skirmish between two AIs
	const AsciiString &getMapName() const { return m_mapName; }

	// Hypersonic @feature (D-110) strike log: each AI munition launch at an object and whether that object dies within
	// STRIKE_OUTCOME_SECONDS (events.txt). MunitionPicker = Legacy runs the D-078 target choice for comparison.
	Bool isLegacyMunitionPicker() const { return m_legacyMunitionPicker; }
	void noteMunitionLaunch( const char *power, const Object *target );

private:

	struct Command
	{
		Int												m_frame;		///< -1: setup (at game start)
		Int												m_line;			///< scenario file line, for messages
		std::vector<AsciiString>	m_args;			///< verb first
	};

	struct CameraKey
	{
		Int					m_frame;
		Bool				m_follow;			///< look at the object m_tag instead of m_x, m_y
		AsciiString	m_tag;
		Real				m_x, m_y;
		Real				m_height;
		Real				m_pitch;			///< degrees
		Real				m_yaw;				///< degrees
	};

	struct LogRequest
	{
		AsciiString	m_what;				///< object tag, or else a template name (every object of it)
		Int					m_everyFrames;
	};

	struct Tracked
	{
		Tracked() : m_lastFrame( -1 ), m_reported( FALSE ) { m_lastPos.zero(); }
		AsciiString	m_label;
		Coord3D			m_lastPos;
		Int					m_lastFrame;		///< -1: not logged yet
		Bool				m_reported;			///< its death or removal is in the log
	};

	Bool parseFile( const AsciiString &path );
	void parseLine( std::vector<AsciiString> &tokens, Int line );
	void runCommand( const Command &cmd );
	void writeLog();
	void logObject( Object *obj, const AsciiString &label );
	void event( const char *format, ... );

	Player *findPlayer( const AsciiString &name ) const;
	Object *findTagged( const AsciiString &tag ) const;
	Bool readPos( const Command &cmd, size_t index, Coord3D *pos ) const;
	Object *placeObject( const AsciiString &tag, const AsciiString &owner, const AsciiString &templateName,
		const Coord3D &pos, Real angleDegrees );
	void applyCamera();
	void takeScreenshot();
	void finish( const char *winner = nullptr );

	// Hypersonic @feature (D-071 AI battle harness)
	struct BattleStats
	{
		Int m_units;
		Int m_buildings;
	};
	void countObjects( BattleStats *iran, BattleStats *enemy ) const;
	void writeBattleLine();
	void writeResult( const char *winner );
	void applyLowDetail();

	// Hypersonic @feature (D-110) strike log
	struct StrikeRecord
	{
		ObjectID		m_target;
		AsciiString	m_targetName;
		AsciiString	m_power;
		Int					m_frame;
		Bool				m_resolved;
	};
	void updateStrikes( Bool atEnd );

	// Hypersonic @feature (D-112) production log (production.csv): objects each side got per template, upgrades it
	// completed, and how busy each kind of production building was (sampled once a game second)
	void sampleProduction();
	void writeProduction();

	AsciiString									m_scenarioFile;
	AsciiString									m_outputDir;
	AsciiString									m_mapName;
	AsciiString									m_enemyFaction;
	Int													m_seed;
	Int													m_durationFrames;
	Bool												m_instantLoad;
	Bool												m_hideUI;
	Int													m_speedFps;					///< Speed: render/logic frame limit, 0 = none (as fast as possible)
	// Hypersonic @feature (D-071 AI battle harness)
	Bool												m_aiBattle;					///< AIBattle: both sides are skirmish AIs, the local player observes
	Int													m_iranSlotState;		///< SlotState of the Iran AI (SLOT_EASY_AI, SLOT_MED_AI, SLOT_BRUTAL_AI)
	Int													m_enemySlotState;
	Int													m_lowDetail;				///< LowDetail: -1 not given (AI battle: yes), 0 no, 1 yes
	Int													m_drawEvery;				///< DrawEvery: render one frame in N (1: every frame)
	FILE*												m_battle;						///< battle.csv
	Bool												m_legacyMunitionPicker;	///< Hypersonic @feature (D-110) MunitionPicker = Legacy
	std::vector<StrikeRecord>		m_strikes;					///< Hypersonic @feature (D-110)
	UnsignedInt									m_battleStartMs;		///< timeGetTime() at the first logic frame (real time of the game)
	// Hypersonic @feature (D-112) production log
	FILE*												m_production;				///< production.csv
	std::map<ObjectID, Bool>		m_seenObjects;			///< objects already counted in m_built
	std::map<AsciiString, Int>	m_built[2];					///< objects per template that appeared for Iran / the enemy
	std::map<AsciiString, Bool>	m_upgradesDone[2];	///< player upgrades already reported
	std::map<AsciiString, Int>	m_busySamples[2];		///< per production template: samples with a non-empty queue
	std::map<AsciiString, Int>	m_allSamples[2];		///< per production template: samples (one per building per second)

	std::vector<Command>				m_commands;			///< in file order; timed ones run when their frame comes
	std::vector<CameraKey>			m_cameraKeys;		///< sorted by frame
	std::vector<Int>						m_shotFrames;		///< sorted, unique
	std::vector<LogRequest>			m_logRequests;
	std::map<AsciiString, ObjectID>	m_tags;
	std::map<ObjectID, Tracked>	m_tracked;

	Player*											m_iran;
	Player*											m_enemy;
	Bool												m_started;					///< onGameStarted has run
	Bool												m_clientStarted;		///< first client update in the game has run
	Bool												m_finished;
	size_t											m_nextCommand;
	size_t											m_nextShot;
	Int													m_shotCount;
	FILE*												m_log;							///< log.csv
	UnsignedInt									m_logStartMs;				///< timeGetTime() when log.csv was opened (wallms column)
	FILE*												m_events;						///< events.txt
};

extern HypersonicScenario *TheHypersonicScenario;	///< null unless started with -hypersonicScenario

/// launch facilities load launchers and TEL bays in one frame (scenario InstantLoad)
inline Bool isHypersonicScenarioInstantLoad() { return TheHypersonicScenario != nullptr && TheHypersonicScenario->isInstantLoad(); }
