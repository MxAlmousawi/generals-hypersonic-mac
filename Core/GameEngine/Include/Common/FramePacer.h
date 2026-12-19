/*
**	Command & Conquer Generals Zero Hour(tm)
**	Copyright 2025 Electronic Arts Inc.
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

#pragma once

#include "Common/FrameRateLimit.h"


// TheSuperHackers @todo Use unsigned integers for fps values
// TheSuperHackers @todo Consolidate the GlobalData::m_useFpsLimit and FramePacer::m_enableFpsLimit
// TheSuperHackers @todo Implement new fast forward in here
class FramePacer
{
public:

	typedef UnsignedInt LogicTimeQueryFlags;
	enum LogicTimeQueryFlags_ CPP_11(: LogicTimeQueryFlags)
	{
		IgnoreFrozenTime = 1<<0, ///< Ignore frozen time for the query
		IgnoreHaltedGame = 1<<1, ///< Ignore halted game for the query
	};

	FramePacer();
	~FramePacer();

	void update(); ///< Signal that the app/render update is done and wait for the fps limit if applicable.
	void reset(); ///< Move the frame timing anchor to now and predict the next update time from the target frame rate. Call after a long blocking operation so its duration does not leak into the next frame delta.

	void setFramesPerSecondLimit( Int fps ); ///< Set the update fps limit.
	Int  getFramesPerSecondLimit() const; ///< Get the update fps limit.
	void enableFramesPerSecondLimit( Bool enable ); ///< Enable or disable the update fps limit.
	Bool isFramesPerSecondLimitEnabled() const; ///< Returns whether the fps limit is enabled here.
	Bool isActualFramesPerSecondLimitEnabled() const; ///< Returns whether the fps limit is actually enabled when considering all game settings and setups.
	Int  getActualFramesPerSecondLimit() const; // Get the actual update fps limit.

	Real getUpdateTime() const; ///< Get the last update delta time in seconds.
	Real getUpdateFps() const; ///< Get the last update fps.
	Real getBaseOverUpdateFpsRatio(Real minUpdateFps = 5.0f); ///< Get the last engine base over update fps ratio. Used to scale user inputs to a frame rate independent speed.

	void setTimeFrozen(Bool frozen); ///< Set time frozen. Allows scripted camera movement.
	void setGameHalted(Bool halted); ///< Set game halted. Does not allow scripted camera movement.
	Bool isTimeFrozen() const;
	Bool isGameHalted() const;

	void setLogicTimeScaleFps( Int fps ); ///< Set the logic time scale fps and therefore scale the simulation time. Is capped by the max render fps and does not apply to network matches.
	Int  getLogicTimeScaleFps() const; ///< Get the raw logic time scale fps value.
	void configureGameLogicRate(Int fps);
	Int takeOfflineLogicFrames(Bool fastMode);
	void changeOfflineLogicTimeScale(FpsValueChange change);
	void enableLogicTimeScale( Bool enable ); ///< Enable or disable the logic time scale setup. If disabled, the simulation time scale is bound to the render frame time or network update time.
	Bool isLogicTimeScaleEnabled() const; ///< Check whether the logic time scale setup is enabled.
	Int  getActualLogicTimeScaleFps(LogicTimeQueryFlags flags = 0) const; ///< Get the real logic time scale fps, depending on the max render fps, network state and enabled state.
	Real getActualLogicTimeScaleRatio(LogicTimeQueryFlags flags = 0) const; ///< Get the real logic time scale ratio, depending on the max render fps, network state and enabled state.
	Real getActualLogicTimeScaleOverFpsRatio(LogicTimeQueryFlags flags = 0) const; ///< Get the real logic time scale over render fps ratio, used to scale down steps in render updates to match logic updates.
	Real getLogicTimeStepSeconds(LogicTimeQueryFlags flags = 0) const; ///< Get the logic time step in seconds
	Real getLogicTimeStepMilliseconds(LogicTimeQueryFlags flags = 0) const; ///< Get the logic time step in milliseconds

	// Hypersonic @feature (Generals Hypersonic D-309 step 2): how much logic time one drawn frame shows, in logic frames:
	// 1 while drawing runs at the logic rate (exactly as before), less when drawing between logic frames. For client
	// effects that count drawn frames (fades, tracers, recoil, wheels, treads) so they last as long as at 30.
	Real getDrawStepScale() const;
	Real getLogicFramePhase() const; ///< Get how far the current render step reaches into the current logic frame, in [0,1]. Used to interpolate render updates between logic updates.

	// Hypersonic @feature Frame Rate option, render only (Generals Hypersonic D-309; D-282 lessons).
	// The player's choice raises only the draw rate. The plain limit (setFramesPerSecondLimit: GameData's
	// FramesPerSecondLimit, the skirmish game speed, a script's SET_FPS_LIMIT, the harness Speed) stays the game speed:
	// while the choice is above it, logic keeps running at the plain limit through the logic time step accumulator. The
	// choice never touches GlobalData::m_framesPerSecondLimit or m_useFpsLimit, so LAN pacing (ConnectionManager) and
	// the new game / restart setup (MSG_NEW_GAME) see exactly what they saw before. 0 = off.
	void setRenderFrameRate( Int fps );
	Int  getRenderFrameRate() const { return m_renderFrameRate; }
	Bool isRenderFrameRateRaised() const; ///< the choice draws faster than the plain limit, which is on
	Bool isDrawingBetweenLogicFrames() const; ///< D-309: drawn frames fall between logic frames, so drawables blend their last two logic transforms

protected:

	FrameRateLimit m_frameRateLimit;
	enum { MaxCatchUpFrames = 8 };
	double m_pendingOfflineFrames = 0.0;

	Int m_maxFPS; ///< Maximum frames per second for rendering
	Int m_logicTimeScaleFPS; ///< Maximum frames per second for logic time scale
	Int m_renderFrameRate; ///< Hypersonic (D-309): the player's Frame Rate option, drawing only; 0 = off

	Real m_updateTime; ///< Last update delta time in seconds
	Real m_logicFramePhase; ///< How far the current render step reaches into the current logic frame, ranging 0 to 1.

	Bool m_enableFpsLimit;
	Bool m_enableLogicTimeScale;
	Bool m_isTimeFrozen;
	Bool m_isGameHalted;
};

extern FramePacer* TheFramePacer;
