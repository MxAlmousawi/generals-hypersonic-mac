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

// FILE: HypersonicScenario.cpp /////////////////////////////////////////////////////////////////
// Desc:   Hypersonic @feature Dev test harness (see HypersonicScenario.h, Generals Hypersonic D-049).
//
//         Scenario file: one "Key = values" per line, ';' or '#' starts a comment, keys ignore case.
//           Map = <map path>                 (default Maps\HypersonicScenario\HypersonicScenario.map)
//           Enemy = <PlayerTemplate>          (default FactionAmerica)
//           Duration = <seconds>              game time, then the game quits
//           Seed = <n>, InstantLoad = Yes|No, HideUI = Yes|No
//           Speed = max|<fps>                 render (= logic) frame rate; default max: as fast as the PC renders
//           Money / Science / Upgrade / Object / Magazine = <args>   setup, run at game start (see runCommand)
//           At = <seconds> <command> <args>    a command at that game time
//           Camera = <seconds> <x> <y> <height> [pitch] [yaw]   or   Camera = <seconds> @<tag> <height> [pitch] [yaw]
//             (@<template>: follows the highest living object of that template)
//           Screenshot = <seconds>,  Screenshots = <from> <to> <every msec>
//           Log = <tag or template> <every msec>
//         Players are "Iran" (the local player), "Enemy" and "Neutral". Positions are world x y on the ground.
///////////////////////////////////////////////////////////////////////////////////////////////////

// INCLUDES ///////////////////////////////////////////////////////////////////////////////////////
#include "PreRTS.h"	// This must go first in EVERY cpp file in the GameEngine

#include "GameLogic/HypersonicScenario.h"

#include "Common/FramePacer.h"
#include "Common/GameEngine.h"
#include "Common/GlobalData.h"
#include "Common/MessageStream.h"
#include "Common/Money.h"
#include "Common/MultiplayerSettings.h"
#include "Common/Player.h"
#include "Common/PlayerList.h"
#include "Common/PlayerTemplate.h"
#include "Common/RandomValue.h"
#include "Common/Science.h"
#include "Common/Team.h"
#include "Common/SpecialPower.h"
#include "Common/ThingFactory.h"
#include "Common/ThingTemplate.h"
#include "Common/Upgrade.h"
#include "GameClient/ControlBar.h"
#include "GameClient/Display.h"
#include "GameClient/Drawable.h"
#include "GameClient/GUICallbacks.h"
#include "GameClient/MapUtil.h"
#include "GameClient/Mouse.h"
#include "GameClient/View.h"
#include "GameLogic/AI.h"
#include "GameLogic/AIPathfind.h"
#include "GameLogic/GameLogic.h"
#include "GameLogic/Module/AIUpdate.h"
#include "GameLogic/Module/BodyModule.h"
#include "GameLogic/Module/CreateModule.h"
#include "GameLogic/Module/MunitionMagazineUpdate.h"
#include "GameLogic/Module/SpecialPowerModule.h"
#include "GameLogic/Object.h"
#include "GameLogic/PartitionManager.h"
#include "GameLogic/Scripts.h"
#include "GameLogic/SidesList.h"
#include "GameLogic/TerrainLogic.h"
#include "GameLogic/Weapon.h"
#include "GameNetwork/GameInfo.h"

#include <algorithm>
#include <stdarg.h>

HypersonicScenario *TheHypersonicScenario = nullptr;

static const char *const DEFAULT_MAP = "Maps\\HypersonicScenario\\HypersonicScenario.map";

//-------------------------------------------------------------------------------------------------
static Int secondsToFrame( const AsciiString &s )
{
	return REAL_TO_INT_FLOOR( (Real)atof( s.str() ) * LOGICFRAMES_PER_SECOND + 0.5f );
}

//-------------------------------------------------------------------------------------------------
static Bool isYes( const AsciiString &s )
{
	return s.compareNoCase( "yes" ) == 0 || s.compareNoCase( "true" ) == 0 || s.compareNoCase( "1" ) == 0;
}

//-------------------------------------------------------------------------------------------------
static Bool is( const AsciiString &s, const char *keyword )
{
	return s.compareNoCase( keyword ) == 0;
}

//-------------------------------------------------------------------------------------------------
/// the names of the set bits, joined by '|'
template <class FLAGS>
static AsciiString bitNames( const FLAGS &flags )
{
	AsciiString result;
	for( Int bit = 0; bit < flags.size(); ++bit )
	{
		const char *name = flags.getBitNameIfSet( bit );
		if( name == nullptr )
			continue;
		if( result.isNotEmpty() )
			result.concat( '|' );
		result.concat( name );
	}
	return result;
}

//-------------------------------------------------------------------------------------------------
/// the camera's object to follow when the name is not a tag: the highest living object of that template
static Coord3D s_lastLookAt;					///< where the camera looked last (a followed object that is gone keeps it there)
static Bool s_haveLastLookAt = FALSE;

static Object *highestOfTemplate( const AsciiString &templateName )
{
	Object *best = nullptr;
	for( Object *obj = TheGameLogic->getFirstObject(); obj; obj = obj->getNextObject() )
	{
		if( obj->isEffectivelyDead() || obj->getTemplate()->getName() != templateName )
			continue;
		if( best == nullptr || obj->getHeightAboveTerrain() > best->getHeightAboveTerrain() )
			best = obj;
	}
	return best;
}

//-------------------------------------------------------------------------------------------------
HypersonicScenario::HypersonicScenario() :
	m_mapName( DEFAULT_MAP ),
	m_enemyFaction( "FactionAmerica" ),
	m_seed( 1 ),
	m_durationFrames( 30 * LOGICFRAMES_PER_SECOND ),
	m_instantLoad( FALSE ),
	m_hideUI( TRUE ),
	m_speedFps( 0 ),
	m_iran( nullptr ),
	m_enemy( nullptr ),
	m_started( FALSE ),
	m_clientStarted( FALSE ),
	m_finished( FALSE ),
	m_nextCommand( 0 ),
	m_nextShot( 0 ),
	m_shotCount( 0 ),
	m_log( nullptr ),
	m_logStartMs( 0 ),
	m_events( nullptr )
{
	m_scenarioFile = TheGlobalData->m_hypersonicScenario;
	m_outputDir = TheGlobalData->m_hypersonicScenarioOutput;
	if( m_outputDir.isEmpty() )
		m_outputDir = ".";
}

//-------------------------------------------------------------------------------------------------
HypersonicScenario::~HypersonicScenario()
{
	if( m_log )
		fclose( m_log );
	if( m_events )
		fclose( m_events );
}

//-------------------------------------------------------------------------------------------------
void HypersonicScenario::event( const char *format, ... )
{
	if( m_events == nullptr )
		return;
	char buffer[1024];
	va_list args;
	va_start( args, format );
	vsnprintf( buffer, sizeof( buffer ), format, args );
	va_end( args );
	buffer[sizeof( buffer ) - 1] = 0;

	UnsignedInt frame = TheGameLogic ? TheGameLogic->getFrame() : 0;
	fprintf( m_events, "[f%05u t%7.2f] %s\n", frame, (Real)frame / LOGICFRAMES_PER_SECOND, buffer );
	fflush( m_events );
}

//-------------------------------------------------------------------------------------------------
Bool HypersonicScenario::parseFile( const AsciiString &path )
{
	FILE *file = fopen( path.str(), "r" );
	if( file == nullptr )
	{
		event( "ERROR cannot open scenario file %s", path.str() );
		return FALSE;
	}

	char line[1024];
	Int lineNumber = 0;
	while( fgets( line, sizeof( line ), file ) )
	{
		++lineNumber;
		char *comment = strpbrk( line, ";#" );
		if( comment )
			*comment = 0;
		char *equals = strchr( line, '=' );
		if( equals == nullptr )
			continue;
		*equals = 0;

		std::vector<AsciiString> tokens;
		AsciiString key( line );
		key.trim();
		tokens.push_back( key );
		AsciiString rest( equals + 1 );
		AsciiString token;
		while( rest.nextToken( &token, " \t\r\n," ) )
			tokens.push_back( token );
		if( key.isNotEmpty() )
			parseLine( tokens, lineNumber );
	}
	fclose( file );
	return TRUE;
}

//-------------------------------------------------------------------------------------------------
void HypersonicScenario::parseLine( std::vector<AsciiString> &tokens, Int line )
{
	const AsciiString &key = tokens[0];
	const size_t count = tokens.size();

	if( is( key, "Map" ) && count > 1 )
		m_mapName = tokens[1];
	else if( is( key, "Enemy" ) && count > 1 )
		m_enemyFaction = tokens[1];
	else if( is( key, "Duration" ) && count > 1 )
		m_durationFrames = secondsToFrame( tokens[1] );
	else if( is( key, "Seed" ) && count > 1 )
		m_seed = atoi( tokens[1].str() );
	else if( is( key, "InstantLoad" ) && count > 1 )
		m_instantLoad = isYes( tokens[1] );
	else if( is( key, "HideUI" ) && count > 1 )
		m_hideUI = isYes( tokens[1] );
	else if( is( key, "Speed" ) && count > 1 )
		m_speedFps = is( tokens[1], "max" ) ? 0 : atoi( tokens[1].str() );
	else if( is( key, "At" ) && count > 2 )
	{
		Command cmd;
		cmd.m_frame = secondsToFrame( tokens[1] );
		cmd.m_line = line;
		cmd.m_args.assign( tokens.begin() + 2, tokens.end() );
		m_commands.push_back( cmd );
	}
	else if( is( key, "Money" ) || is( key, "Science" ) || is( key, "Upgrade" ) || is( key, "Object" ) || is( key, "Magazine" ) )
	{
		Command cmd;
		cmd.m_frame = -1;
		cmd.m_line = line;
		cmd.m_args = tokens;
		m_commands.push_back( cmd );
	}
	else if( is( key, "Camera" ) && count > 3 )
	{
		CameraKey cam;
		cam.m_frame = secondsToFrame( tokens[1] );
		size_t next;
		if( tokens[2].startsWith( "@" ) )
		{
			cam.m_follow = TRUE;
			cam.m_tag = tokens[2].str() + 1;
			cam.m_x = cam.m_y = 0.0f;
			next = 3;
		}
		else
		{
			cam.m_follow = FALSE;
			cam.m_x = (Real)atof( tokens[2].str() );
			cam.m_y = (Real)atof( tokens[3].str() );
			next = 4;
		}
		cam.m_height = count > next ? (Real)atof( tokens[next].str() ) : 300.0f;
		cam.m_pitch = count > next + 1 ? (Real)atof( tokens[next + 1].str() ) : 37.5f;
		cam.m_yaw = count > next + 2 ? (Real)atof( tokens[next + 2].str() ) : 0.0f;
		size_t at = 0;
		while( at < m_cameraKeys.size() && m_cameraKeys[at].m_frame <= cam.m_frame )
			++at;
		m_cameraKeys.insert( m_cameraKeys.begin() + at, cam );
	}
	else if( is( key, "Screenshot" ) && count > 1 )
	{
		m_shotFrames.push_back( secondsToFrame( tokens[1] ) );
	}
	else if( is( key, "Screenshots" ) && count > 3 )
	{
		Int from = secondsToFrame( tokens[1] );
		Int to = secondsToFrame( tokens[2] );
		Int every = REAL_TO_INT_FLOOR( (Real)atof( tokens[3].str() ) * LOGICFRAMES_PER_MSEC_REAL + 0.5f );
		if( every < 1 )
			every = 1;
		for( Int frame = from; frame <= to; frame += every )
			m_shotFrames.push_back( frame );
	}
	else if( is( key, "Log" ) && count > 1 )
	{
		LogRequest request;
		request.m_what = tokens[1];
		request.m_everyFrames = count > 2 ? REAL_TO_INT_FLOOR( (Real)atof( tokens[2].str() ) * LOGICFRAMES_PER_MSEC_REAL + 0.5f ) : LOGICFRAMES_PER_SECOND;
		if( request.m_everyFrames < 1 )
			request.m_everyFrames = 1;
		m_logRequests.push_back( request );
	}
	else
	{
		event( "WARNING line %d: unknown or incomplete key '%s'", line, key.str() );
	}
}

//-------------------------------------------------------------------------------------------------
// Client, once the intro is done: set up the skirmish like the skirmish menu does and start it.
//-------------------------------------------------------------------------------------------------
void HypersonicScenario::startGame()
{
	AsciiString eventsPath;
	eventsPath.format( "%s\\events.txt", m_outputDir.str() );
	m_events = fopen( eventsPath.str(), "w" );
	event( "scenario %s", m_scenarioFile.str() );

	if( !parseFile( m_scenarioFile ) )
	{
		TheGameEngine->setQuitting( TRUE );
		return;
	}

	// stable sort by frame (setup commands have frame -1): insertion sort keeps the file order of equal frames
	for( size_t sorted = 1; sorted < m_commands.size(); ++sorted )
	{
		Command cmd = m_commands[sorted];
		size_t at = sorted;
		while( at > 0 && m_commands[at - 1].m_frame > cmd.m_frame )
		{
			m_commands[at] = m_commands[at - 1];
			--at;
		}
		m_commands[at] = cmd;
	}
	std::sort( m_shotFrames.begin(), m_shotFrames.end() );
	m_shotFrames.erase( std::unique( m_shotFrames.begin(), m_shotFrames.end() ), m_shotFrames.end() );

	AsciiString logPath;
	logPath.format( "%s\\log.csv", m_outputDir.str() );
	m_log = fopen( logPath.str(), "w" );
	m_logStartMs = timeGetTime();
	if( m_log )
		fprintf( m_log, "frame,time,label,id,template,owner,x,y,z,height,hp,maxhp,speed,vspeed,status,model,wallms\n" );

	const Int iranTemplate = ThePlayerTemplateStore->getTemplateNumByName( "FactionIran" );
	const Int enemyTemplate = ThePlayerTemplateStore->getTemplateNumByName( m_enemyFaction );
	if( iranTemplate < 0 || enemyTemplate < 0 )
	{
		event( "ERROR unknown PlayerTemplate (FactionIran or %s)", m_enemyFaction.str() );
		TheGameEngine->setQuitting( TRUE );
		return;
	}

	// the intro left this set (Intro::doPostIntro); the main menu would clear it. While set nothing is drawn.
	TheWritableGlobalData->m_breakTheMovie = FALSE;

	// no shell, and quit to the desktop when the game ends (GameLogicDispatch, Shell)
	TheWritableGlobalData->m_initialFile = m_mapName;

	if( TheSkirmishGameInfo == nullptr )
		TheSkirmishGameInfo = NEW SkirmishGameInfo;
	TheSkirmishGameInfo->init();
	TheSkirmishGameInfo->clearSlotList();
	TheSkirmishGameInfo->reset();
	TheSkirmishGameInfo->setLocalIP( 0 );
	TheSkirmishGameInfo->enterGame();

	GameSlot iran;
	iran.setState( SLOT_PLAYER, UnicodeString( L"Iran" ) );
	iran.setName( UnicodeString( L"Iran" ) );
	iran.setColor( 0 );
	iran.setPlayerTemplate( iranTemplate );
	iran.setStartPos( 0 );
	iran.setTeamNumber( -1 );
	TheSkirmishGameInfo->setSlot( 0, iran );

	GameSlot enemy;
	enemy.setState( SLOT_EASY_AI );
	enemy.setColor( 1 );
	enemy.setPlayerTemplate( enemyTemplate );
	enemy.setStartPos( 1 );
	enemy.setTeamNumber( -1 );
	TheSkirmishGameInfo->setSlot( 1, enemy );

	TheSkirmishGameInfo->setSeed( m_seed );
	TheSkirmishGameInfo->setStartingCash( TheMultiplayerSettings->getDefaultStartingMoney() );
	TheSkirmishGameInfo->setSuperweaponRestriction( 0 );
	TheSkirmishGameInfo->setMap( m_mapName );
	const MapMetaData *md = TheMapCache ? TheMapCache->findMap( m_mapName ) : nullptr;
	if( md == nullptr )
		event( "WARNING map %s is not in the map cache", m_mapName.str() );
	TheSkirmishGameInfo->setMapCRC( md ? md->m_CRC : 0 );
	TheSkirmishGameInfo->setMapSize( md ? md->m_filesize : 0 );

	TheWritableGlobalData->m_mapName = m_mapName;
	TheSkirmishGameInfo->startGame( 0 );
	InitRandom( m_seed );

	GameMessage *msg = TheMessageStream->appendMessage( GameMessage::MSG_NEW_GAME );
	msg->appendIntegerArgument( GAME_SKIRMISH );
	msg->appendIntegerArgument( DIFFICULTY_NORMAL );
	msg->appendIntegerArgument( 0 );
	msg->appendIntegerArgument( LOGICFRAMES_PER_SECOND );
	event( "starting %s, Iran vs %s, %d frames", m_mapName.str(), m_enemyFaction.str(), m_durationFrames );
}

//-------------------------------------------------------------------------------------------------
// Logic, end of GameLogic::startNewGame (before the first logic update): take the enemy's AI and every script
// away, reveal the map, run the setup commands.
//-------------------------------------------------------------------------------------------------
void HypersonicScenario::onGameStarted()
{
	m_iran = ThePlayerList->getLocalPlayer();
	m_enemy = nullptr;
	for( Int index = 0; index < ThePlayerList->getPlayerCount(); ++index )
	{
		Player *player = ThePlayerList->getNthPlayer( index );
		if( player == nullptr || player == m_iran || player == ThePlayerList->getNeutralPlayer() || player->getPlayerTemplate() == nullptr )
			continue;
		if( m_enemy == nullptr || player->getPlayerTemplate()->getName().compareNoCase( m_enemyFaction ) == 0 )
			m_enemy = player;
	}
	if( m_enemy )
		m_enemy->setPlayerType( PLAYER_HUMAN, FALSE );	// no AI: it only does what the scenario says

	for( Int side = 0; side < TheSidesList->getNumSides(); ++side )
	{
		ScriptList *scripts = TheSidesList->getSideInfo( side )->getScriptList();
		deleteInstance( scripts );
		TheSidesList->getSideInfo( side )->setScriptList( newInstance( ScriptList ) );
	}

	if( m_iran )
		ThePartitionManager->revealMapForPlayerPermanently( m_iran->getPlayerIndex() );

	m_started = TRUE;
	event( "game started: Iran player %d, enemy player %d", m_iran ? m_iran->getPlayerIndex() : -1, m_enemy ? m_enemy->getPlayerIndex() : -1 );

	while( m_nextCommand < m_commands.size() && m_commands[m_nextCommand].m_frame < 0 )
		runCommand( m_commands[m_nextCommand++] );
}

//-------------------------------------------------------------------------------------------------
Player *HypersonicScenario::findPlayer( const AsciiString &name ) const
{
	if( is( name, "Iran" ) )
		return m_iran;
	if( is( name, "Enemy" ) )
		return m_enemy;
	if( is( name, "Neutral" ) )
		return ThePlayerList->getNeutralPlayer();
	return nullptr;
}

//-------------------------------------------------------------------------------------------------
Object *HypersonicScenario::findTagged( const AsciiString &tag ) const
{
	AsciiString name = tag.startsWith( "@" ) ? AsciiString( tag.str() + 1 ) : tag;
	std::map<AsciiString, ObjectID>::const_iterator it = m_tags.find( name );
	if( it == m_tags.end() )
		return nullptr;
	return TheGameLogic->findObjectByID( it->second );
}

//-------------------------------------------------------------------------------------------------
Bool HypersonicScenario::readPos( const Command &cmd, size_t index, Coord3D *pos ) const
{
	if( cmd.m_args.size() <= index + 1 )
		return FALSE;
	pos->x = (Real)atof( cmd.m_args[index].str() );
	pos->y = (Real)atof( cmd.m_args[index + 1].str() );
	pos->z = TheTerrainLogic->getGroundHeight( pos->x, pos->y );
	return TRUE;
}

//-------------------------------------------------------------------------------------------------
// Like GameLogic's placeObjectAtPosition for the skirmish start buildings: a finished object.
//-------------------------------------------------------------------------------------------------
Object *HypersonicScenario::placeObject( const AsciiString &tag, const AsciiString &owner, const AsciiString &templateName,
	const Coord3D &pos, Real angleDegrees )
{
	Player *player = findPlayer( owner );
	const ThingTemplate *tmpl = TheThingFactory->findTemplate( templateName );
	if( player == nullptr || tmpl == nullptr )
	{
		event( "ERROR Object %s: unknown owner '%s' or template '%s'", tag.str(), owner.str(), templateName.str() );
		return nullptr;
	}

	Team *team = player->getDefaultTeam();
	Object *obj = TheThingFactory->newObject( tmpl, team );
	if( obj == nullptr )
		return nullptr;
	obj->setOrientation( angleDegrees * PI / 180.0f );
	obj->setPosition( &pos );
	for( BehaviorModule **m = obj->getBehaviorModules(); *m; ++m )
	{
		CreateModuleInterface *create = (*m)->getCreate();
		if( create )
			create->onBuildComplete();
	}
	if( team )
		team->setActive();
	TheAI->pathfinder()->addObjectToPathfindMap( obj );
	if( obj->isKindOf( KINDOF_STRUCTURE ) )
	{
		player->onStructureCreated( nullptr, obj );
		player->onStructureConstructionComplete( nullptr, obj, FALSE );
	}
	else
	{
		player->onUnitCreated( nullptr, obj );
	}

	m_tags[tag] = obj->getID();
	event( "placed %s = %s (id %d) for %s at %.0f %.0f", tag.str(), templateName.str(), (Int)obj->getID(), owner.str(), pos.x, pos.y );
	return obj;
}

//-------------------------------------------------------------------------------------------------
// Commands (setup keys or "At = <seconds> <command> ..."):
//   Object <tag> <owner> <template> <x> <y> [angle]      Money <player> <amount>
//   Science <player> <science>                          Upgrade <player|tag> <upgrade>
//   Magazine <tag> <munition template> <count>           Kill <tag>
//   Power <tag> <special power> [<x> <y> | @<target>]    Move <tag> <x> <y>
//   Attack <tag> <target tag>                           AttackGround <tag> <x> <y>
//   Stop <tag>
//-------------------------------------------------------------------------------------------------
void HypersonicScenario::runCommand( const Command &cmd )
{
	const std::vector<AsciiString> &a = cmd.m_args;
	const AsciiString &verb = a[0];
	const size_t n = a.size();
	Coord3D pos;

	if( is( verb, "Object" ) && n >= 6 )
	{
		readPos( cmd, 4, &pos );
		placeObject( a[1], a[2], a[3], pos, n > 6 ? (Real)atof( a[6].str() ) : 0.0f );
	}
	else if( is( verb, "Money" ) && n >= 3 )
	{
		Player *player = findPlayer( a[1] );
		if( player == nullptr )
		{
			event( "ERROR line %d: unknown player %s", cmd.m_line, a[1].str() );
			return;
		}
		Money *money = player->getMoney();
		money->withdraw( money->countMoney(), FALSE );
		money->deposit( (UnsignedInt)atoi( a[2].str() ), FALSE, FALSE );
		event( "money %s = %u", a[1].str(), money->countMoney() );
	}
	else if( is( verb, "Science" ) && n >= 3 )
	{
		Player *player = findPlayer( a[1] );
		ScienceType science = TheScienceStore->getScienceFromInternalName( a[2] );
		if( player == nullptr || science == SCIENCE_INVALID )
		{
			event( "ERROR line %d: Science %s %s: unknown player or science", cmd.m_line, a[1].str(), a[2].str() );
			return;
		}
		Bool ok = player->grantScience( science );
		event( "science %s %s: %s", a[1].str(), a[2].str(), ok ? "granted" : "not granted" );
	}
	else if( is( verb, "Upgrade" ) && n >= 3 )
	{
		const UpgradeTemplate *upgrade = TheUpgradeCenter->findUpgrade( a[2] );
		if( upgrade == nullptr )
		{
			event( "ERROR line %d: unknown upgrade %s", cmd.m_line, a[2].str() );
			return;
		}
		Player *player = findPlayer( a[1] );
		Object *obj = player ? nullptr : findTagged( a[1] );
		if( player && upgrade->getUpgradeType() == UPGRADE_TYPE_PLAYER )
			player->addUpgrade( upgrade, UPGRADE_STATUS_COMPLETE );
		else if( player )
		{
			for( Object *each = TheGameLogic->getFirstObject(); each; each = each->getNextObject() )
				if( each->getControllingPlayer() == player )
					each->giveUpgrade( upgrade );
		}
		else if( obj )
			obj->giveUpgrade( upgrade );
		else
		{
			event( "ERROR line %d: Upgrade: unknown player or tag %s", cmd.m_line, a[1].str() );
			return;
		}
		event( "upgrade %s %s", a[1].str(), a[2].str() );
	}
	else if( is( verb, "Magazine" ) && n >= 4 )
	{
		Object *obj = findTagged( a[1] );
		const ThingTemplate *munition = TheThingFactory->findTemplate( a[2] );
		MunitionMagazineInterface *magazine = nullptr;
		if( obj )
		{
			for( BehaviorModule **m = obj->getBehaviorModules(); *m && magazine == nullptr; ++m )
			{
				MunitionMagazineInterface *mi = (*m)->getMunitionMagazineInterface();
				if( mi && munition && mi->storesMunition( munition ) )
					magazine = mi;
			}
		}
		if( magazine == nullptr )
		{
			event( "ERROR line %d: Magazine %s %s: no such object or it does not store that munition", cmd.m_line, a[1].str(), a[2].str() );
			return;
		}
		Int count = atoi( a[3].str() );
		for( Int i = 0; i < count; ++i )
			magazine->addMunition( munition );
		event( "magazine %s + %d %s (stored %d)", a[1].str(), count, a[2].str(), magazine->getStoredCount( nullptr ) );
	}
	else if( is( verb, "Kill" ) && n >= 2 )
	{
		Object *obj = findTagged( a[1] );
		if( obj )
			obj->kill();
		event( "kill %s: %s", a[1].str(), obj ? "done" : "no such object" );
	}
	else if( is( verb, "Power" ) && n >= 3 )
	{
		Object *obj = findTagged( a[1] );
		const SpecialPowerTemplate *power = TheSpecialPowerStore->findSpecialPowerTemplate( a[2] );
		SpecialPowerModuleInterface *module = ( obj && power ) ? obj->getSpecialPowerModule( power ) : nullptr;
		if( module == nullptr )
		{
			event( "ERROR line %d: Power %s %s: no such object or power module", cmd.m_line, a[1].str(), a[2].str() );
			return;
		}
		if( n >= 4 && a[3].startsWith( "@" ) )
		{
			Object *target = findTagged( a[3] );
			if( target )
				module->doSpecialPowerAtObject( target, COMMAND_FIRED_BY_SCRIPT );
			event( "power %s %s at %s%s", a[1].str(), a[2].str(), a[3].str(), target ? "" : " (no such target)" );
		}
		else if( readPos( cmd, 3, &pos ) )
		{
			module->doSpecialPowerAtLocation( &pos, INVALID_ANGLE, COMMAND_FIRED_BY_SCRIPT );
			event( "power %s %s at %.0f %.0f", a[1].str(), a[2].str(), pos.x, pos.y );
		}
		else
		{
			module->doSpecialPower( COMMAND_FIRED_BY_SCRIPT );
			event( "power %s %s", a[1].str(), a[2].str() );
		}
	}
	else if( is( verb, "Move" ) || is( verb, "Attack" ) || is( verb, "AttackGround" ) || is( verb, "Stop" ) )
	{
		Object *obj = n >= 2 ? findTagged( a[1] ) : nullptr;
		AIUpdateInterface *ai = obj ? obj->getAI() : nullptr;
		if( ai == nullptr )
		{
			event( "ERROR line %d: %s: no such object or it has no AI", cmd.m_line, verb.str() );
			return;
		}
		if( is( verb, "Move" ) && readPos( cmd, 2, &pos ) )
			ai->aiMoveToPosition( &pos, CMD_FROM_SCRIPT );
		else if( is( verb, "AttackGround" ) && readPos( cmd, 2, &pos ) )
			ai->aiAttackPosition( &pos, NO_MAX_SHOTS_LIMIT, CMD_FROM_SCRIPT );
		else if( is( verb, "Attack" ) && n >= 3 && findTagged( a[2] ) )
			ai->aiAttackObject( findTagged( a[2] ), NO_MAX_SHOTS_LIMIT, CMD_FROM_SCRIPT );
		else if( is( verb, "Stop" ) )
			ai->aiIdle( CMD_FROM_SCRIPT );
		else
		{
			event( "ERROR line %d: %s: bad arguments", cmd.m_line, verb.str() );
			return;
		}
		event( "%s %s", verb.str(), a[1].str() );
	}
	else
	{
		event( "ERROR line %d: unknown or incomplete command '%s'", cmd.m_line, verb.str() );
	}
}

//-------------------------------------------------------------------------------------------------
void HypersonicScenario::logObject( Object *obj, const AsciiString &label )
{
	const UnsignedInt frame = TheGameLogic->getFrame();
	const Coord3D *pos = obj->getPosition();
	Tracked &tracked = m_tracked[obj->getID()];
	Bool first = tracked.m_lastFrame < 0;
	Real speed = 0.0f;
	Real vspeed = 0.0f;
	if( !first && (Int)frame > tracked.m_lastFrame )
	{
		const Real seconds = (Real)( (Int)frame - tracked.m_lastFrame ) / LOGICFRAMES_PER_SECOND;
		const Real dx = pos->x - tracked.m_lastPos.x;
		const Real dy = pos->y - tracked.m_lastPos.y;
		const Real dz = pos->z - tracked.m_lastPos.z;
		speed = sqrtf( dx * dx + dy * dy + dz * dz ) / seconds;
		vspeed = dz / seconds;
	}
	tracked.m_label = label;
	tracked.m_lastPos = *pos;
	tracked.m_lastFrame = (Int)frame;

	const BodyModuleInterface *body = obj->getBodyModule();
	const Player *owner = obj->getControllingPlayer();
	const char *ownerName = owner == m_iran ? "Iran" : owner == m_enemy ? "Enemy" : "Neutral";
	AsciiString statusText = bitNames( obj->getStatusBits() );
	AsciiString modelText;
	if( obj->getDrawable() )
		modelText = bitNames( obj->getDrawable()->getModelConditionFlags() );
	AsciiString speedText, vspeedText;
	if( !first )
	{
		speedText.format( "%.1f", speed );
		vspeedText.format( "%.1f", vspeed );
	}

	fprintf( m_log, "%u,%.3f,%s,%d,%s,%s,%.1f,%.1f,%.1f,%.1f,%.1f,%.1f,%s,%s,%s,%s,%u\n",
		frame, (Real)frame / LOGICFRAMES_PER_SECOND, label.str(), (Int)obj->getID(), obj->getTemplate()->getName().str(),
		ownerName, pos->x, pos->y, pos->z, obj->getHeightAboveTerrain(),
		body ? body->getHealth() : 0.0f, body ? body->getMaxHealth() : 0.0f,
		speedText.str(), vspeedText.str(),
		statusText.str(), modelText.str(), (UnsignedInt)( timeGetTime() - m_logStartMs ) );	// wallms (D-048): real time, frame pacing
}

//-------------------------------------------------------------------------------------------------
void HypersonicScenario::writeLog()
{
	if( m_log == nullptr )
		return;
	const Int frame = (Int)TheGameLogic->getFrame();
	std::map<ObjectID, Bool> seen;

	for( size_t r = 0; r < m_logRequests.size(); ++r )
	{
		const LogRequest &request = m_logRequests[r];
		if( frame % request.m_everyFrames != 0 )
			continue;
		Object *tagged = findTagged( request.m_what );
		if( tagged )
		{
			seen[tagged->getID()] = TRUE;
			logObject( tagged, request.m_what );
			continue;
		}
		for( Object *obj = TheGameLogic->getFirstObject(); obj; obj = obj->getNextObject() )
		{
			if( obj->getTemplate()->getName() != request.m_what || seen.find( obj->getID() ) != seen.end() )
				continue;
			seen[obj->getID()] = TRUE;
			logObject( obj, request.m_what );
		}
	}

	// objects logged before that are dead or gone now
	for( std::map<ObjectID, Tracked>::iterator it = m_tracked.begin(); it != m_tracked.end(); ++it )
	{
		Tracked &tracked = it->second;
		if( tracked.m_reported )
			continue;
		Object *obj = TheGameLogic->findObjectByID( it->first );
		if( obj != nullptr && !obj->isEffectivelyDead() )
			continue;
		const char *what = obj ? "DIED" : "REMOVED";
		tracked.m_reported = TRUE;
		event( "%s id %d %s near %.0f %.0f %.0f (last logged frame %d)", tracked.m_label.str(), (Int)it->first, what,
			tracked.m_lastPos.x, tracked.m_lastPos.y, tracked.m_lastPos.z, tracked.m_lastFrame );
		fprintf( m_log, "%d,%.3f,%s,%d,,,%.1f,%.1f,%.1f,,,,,,%s,,\n", frame, (Real)frame / LOGICFRAMES_PER_SECOND,
			tracked.m_label.str(), (Int)it->first, tracked.m_lastPos.x, tracked.m_lastPos.y, tracked.m_lastPos.z, what );
	}
	fflush( m_log );
}

//-------------------------------------------------------------------------------------------------
void HypersonicScenario::logicUpdate()
{
	if( !m_started || m_finished )
		return;
	const Int frame = (Int)TheGameLogic->getFrame();
	while( m_nextCommand < m_commands.size() && m_commands[m_nextCommand].m_frame <= frame )
		runCommand( m_commands[m_nextCommand++] );
	writeLog();
}

//-------------------------------------------------------------------------------------------------
void HypersonicScenario::applyCamera()
{
	if( m_cameraKeys.empty() || TheTacticalView == nullptr )
		return;
	const Real frame = (Real)TheGameLogic->getFrame();
	size_t next = 0;
	while( next < m_cameraKeys.size() && (Real)m_cameraKeys[next].m_frame <= frame )
		++next;
	const CameraKey &a = m_cameraKeys[next > 0 ? next - 1 : 0];
	const CameraKey &b = m_cameraKeys[next < m_cameraKeys.size() ? next : m_cameraKeys.size() - 1];
	Real t = 0.0f;
	if( b.m_frame > a.m_frame )
		t = ( frame - (Real)a.m_frame ) / (Real)( b.m_frame - a.m_frame );
	if( t < 0.0f ) t = 0.0f;
	if( t > 1.0f ) t = 1.0f;

	Coord3D posA, posB;
	posA.x = a.m_x; posA.y = a.m_y; posA.z = 0.0f;
	posB.x = b.m_x; posB.y = b.m_y; posB.z = 0.0f;
	Object *followA = a.m_follow ? findTagged( a.m_tag ) : nullptr;
	Object *followB = b.m_follow ? findTagged( b.m_tag ) : nullptr;
	if( a.m_follow && followA == nullptr )
		followA = highestOfTemplate( a.m_tag );
	if( b.m_follow && followB == nullptr )
		followB = highestOfTemplate( b.m_tag );
	if( followA ) posA = *followA->getPosition();
	else if( a.m_follow && s_haveLastLookAt ) posA = s_lastLookAt;
	if( followB ) posB = *followB->getPosition();
	else if( b.m_follow && s_haveLastLookAt ) posB = s_lastLookAt;

	Coord3D pos;
	pos.x = posA.x + ( posB.x - posA.x ) * t;
	pos.y = posA.y + ( posB.y - posA.y ) * t;
	pos.z = TheTerrainLogic->getGroundHeight( pos.x, pos.y );
	s_lastLookAt = pos;
	s_haveLastLookAt = TRUE;
	const Real height = a.m_height + ( b.m_height - a.m_height ) * t;
	const Real pitch = a.m_pitch + ( b.m_pitch - a.m_pitch ) * t;
	const Real yaw = a.m_yaw + ( b.m_yaw - a.m_yaw ) * t;

	TheTacticalView->setZoomLimited( FALSE );
	TheTacticalView->setAngle( yaw * PI / 180.0f );
	TheTacticalView->setPitch( pitch * PI / 180.0f );
	TheTacticalView->lookAt( &pos );
	TheTacticalView->setHeightAboveGround( height );
}

//-------------------------------------------------------------------------------------------------
void HypersonicScenario::takeScreenshot()
{
	const UnsignedInt frame = TheGameLogic->getFrame();
	AsciiString path;
	path.format( "%s\\shot_f%05u_t%06.2f.png", m_outputDir.str(), frame, (Real)frame / LOGICFRAMES_PER_SECOND );
	TheDisplay->takeScreenShotToFile( path.str() );
	++m_shotCount;
}

//-------------------------------------------------------------------------------------------------
void HypersonicScenario::finish()
{
	m_finished = TRUE;
	event( "done: %d screenshots", m_shotCount );
	AsciiString donePath;
	donePath.format( "%s\\done.txt", m_outputDir.str() );
	FILE *done = fopen( donePath.str(), "w" );
	if( done )
	{
		fprintf( done, "frames %u\nscreenshots %d\n", TheGameLogic->getFrame(), m_shotCount );
		fclose( done );
	}
	if( m_log )
	{
		fclose( m_log );
		m_log = nullptr;
	}
	TheGameEngine->setQuitting( TRUE );
}

//-------------------------------------------------------------------------------------------------
// Client, start of each GameClient::update: a screenshot asked for here is taken at the end of this update's draw.
//-------------------------------------------------------------------------------------------------
void HypersonicScenario::clientUpdate()
{
	if( !m_started || m_finished || !TheGameLogic->isInGame() || TheGameLogic->isLoadingMap() )
		return;

	if( !m_clientStarted )
	{
		m_clientStarted = TRUE;
		// Hypersonic @feature (D-048) run as fast as possible: the logic time scale stays off, so the engine runs one
		// logic frame per rendered frame (canUpdateRegularGameLogic) and every time in the file stays logic time;
		// only the render frame limit goes (Speed = max) or is set to Speed fps.
		TheFramePacer->enableLogicTimeScale( FALSE );
		if( m_speedFps > 0 )
		{
			TheFramePacer->setFramesPerSecondLimit( m_speedFps );
			TheWritableGlobalData->m_useFpsLimit = TRUE;
		}
		else
		{
			TheWritableGlobalData->m_useFpsLimit = FALSE;
		}
		event( "speed: %s", m_speedFps > 0 ? "limited" : "max (render frame limit off)" );
		if( m_hideUI )
		{
			HideControlBar();
			if( TheMouse )
				TheMouse->setVisibility( FALSE );
		}
	}

	const Int frame = (Int)TheGameLogic->getFrame();
	if( m_nextShot < m_shotFrames.size() && m_shotFrames[m_nextShot] <= frame )
	{
		takeScreenshot();
		while( m_nextShot < m_shotFrames.size() && m_shotFrames[m_nextShot] <= frame )
			++m_nextShot;
	}

	if( frame >= m_durationFrames )
	{
		finish();
		return;
	}

	applyCamera();
}
