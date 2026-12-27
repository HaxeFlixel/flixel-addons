package flixel.addons.tile;

/**
 * Plans fixed-step input for a rectangular actor on a static grid of solid square tiles.
 * Coordinates are local to the map. The sides and top are closed, the bottom is open.
 * Enforce those boundaries during replay. FlxTilemap alone does not enclose a level.
 * Slopes, moving platforms and one-way tiles are outside this collision model.
 *
 * ```haxe
 * var finder = new FlxPlatformerPathfinder(map.getData(true), map.widthInTiles, {
 *     tileSize: 16, width: actor.width, height: actor.height, fps: 60,
 *     gravity: 720, jumpHeight: 40, acceleration: 720, maxSpeed: 120
 * });
 * actor.acceleration.y = 720;
 * actor.drag.x = 720;
 * actor.maxVelocity.set(120, 0);
 * var path = finder.findPath(actor.x - map.x, actor.y - map.y, col, row, actor.velocity.x, actor.velocity.y);
 * // Before each physics update, for frames 0 through move.frames - 1 of each move:
 * actor.acceleration.x = move.direction * 720;
 * if (frame == 0 && move.jump)
 *     actor.velocity.y = -finder.jumpSpeed;
 * ```
 *
 * Replan from the actual position and velocity when the target moves or collision response
 * diverges from the simulation. A route ends on arrival and may have residual velocity.
 */
class FlxPlatformerPathfinder
{
	static inline final BEAM_WIDTH = 32;

	public final jumpSpeed:Float;

	final tiles:Array<Int>;
	final columns:Int;
	final rows:Int;
	final size:Float;
	final width:Float;
	final height:Float;
	final dt:Float;
	final gravity:Float;
	final acceleration:Float;
	final maxSpeed:Float;

	/**
	 * Keeps a reference to a row-major grid (zero is empty, nonzero is solid).
	 * Dimensions and jump height are in pixels, velocities and accelerations use seconds.
	 */
	public function new(tiles:Array<Int>, columns:Int, settings:FlxPlatformerSettings)
	{
		if (columns <= 0 || tiles.length == 0 || tiles.length % columns != 0)
			throw "Expected a rectangular tile grid";
		for (value in [settings.tileSize, settings.width, settings.height, settings.fps, settings.gravity,
			settings.acceleration, settings.maxSpeed])
		{
			if (!Math.isFinite(value) || value <= 0)
				throw "Dimensions, fps, gravity, acceleration and speed must be positive and finite";
		}
		if (!Math.isFinite(settings.jumpHeight) || settings.jumpHeight < 0)
			throw "Jump height must be finite and nonnegative";

		this.tiles = tiles;
		this.columns = columns;
		rows = Std.int(tiles.length / columns);
		size = settings.tileSize;
		width = settings.width;
		height = settings.height;
		dt = 1 / settings.fps;
		gravity = settings.gravity * dt;
		acceleration = settings.acceleration * dt;
		maxSpeed = settings.maxSpeed;
		jumpSpeed = Math.sqrt(2 * settings.gravity * settings.jumpHeight);
	}

	/**
	 * Start at the actor's top left. The goal is the empty tile containing the centre
	 * of its feet just above a landing surface. Returns [] if already there, or null
	 * for invalid endpoints or if the bounded search finds no route.
	 *
	 * The search samples inputs every stepFrames ticks or on landing.
	 * Smaller intervals allow finer turns.
	 * At most maxNodes states are expanded. Pruning can miss routes on complex maps.
	 */
	public function findPath(x:Float, y:Float, goalX:Int, goalY:Int, vx:Float = 0, vy:Float = 0, stepFrames:Int = 5,
			maxNodes:Int = 1500):Null<Array<FlxPlatformerMove>>
	{
		if (stepFrames <= 0 || maxNodes < 0)
			throw "Expected a positive step duration and a nonnegative search budget";
		if (goalX < 0 || goalX >= columns || goalY < 0 || goalY >= rows - 1 || tiles[goalY * columns + goalX] != 0)
			return null;
		if (!Math.isFinite(x) || !Math.isFinite(y) || !Math.isFinite(vx) || !Math.isFinite(vy))
			return null;
		x = snap(x, width);
		y = snap(y, height);
		if (x < 0 || y < 0 || x + width > columns * size || y + height > rows * size)
			return null;
		for (row in Math.floor(y / size)...Math.ceil((y + height) / size))
			if (blocked(false, row, x, x + width))
				return null;

		var start = new PlatformerState(x, y, vx, vy);
		if (grounded(start) && atGoal(start, goalX, goalY))
			return [];

		// Beam search. Keep full precision for integration, quantize only for duplicate detection.
		var frontier = [start];
		var seen = new Map<String, Bool>();
		var xBin = Math.min(size / 4, maxSpeed * dt * stepFrames);
		var targetX = (goalX + 0.5) * size - width / 2;
		var targetY = (goalY + 1) * size - height;
		while (frontier.length > 0)
		{
			var next:Array<PlatformerState> = [];
			for (state in frontier)
			{
				if (maxNodes-- <= 0)
					return null;
				var canJump = jumpSpeed > 0 && grounded(state);
				var toward = state.x < targetX ? 1 : -1;
				for (action in 0...(canJump ? 6 : 3))
				{
					// Try moving toward the goal, braking, then reversing, with and without a jump.
					var direction = toward * (1 - action % 3);
					var jump = action >= 3;
					var child = simulate(state, direction, jump, stepFrames, goalX, goalY);
					if (child == null)
						continue;
					if (grounded(child) && atGoal(child, goalX, goalY))
						return moves(child);
					var key = Math.floor(child.x / xBin) + ":" + Math.floor(child.y * 4 / size) + ":"
						+ Math.round(child.vx / Math.min(acceleration, maxSpeed)) + ":"
						+ Math.round(child.vy / gravity) + ":" + grounded(child);
					if (seen.exists(key))
						continue;
					seen.set(key, true);
					// A jump may temporarily move away from a goal on the same level.
					child.distance = Math.abs(child.x - targetX) + 0.5 * Math.abs(child.y - targetY);
					next.push(child);
				}
			}
			if (next.length > BEAM_WIDTH)
			{
				next.sort((a, b) -> a.distance < b.distance ? -1 : a.distance > b.distance ? 1 : 0);
				next.resize(BEAM_WIDTH);
			}
			frontier = next;
		}
		return null;
	}

	function simulate(state:PlatformerState, direction:Int, jump:Bool, stepFrames:Int, goalX:Int, goalY:Int):Null<PlatformerState>
	{
		var child = new PlatformerState(state.x, state.y, state.vx, jump ? -jumpSpeed : state.vy);
		child.parent = state;
		child.direction = direction;
		child.jump = jump;
		var inAir = jump || !grounded(state);
		while (child.frames < stepFrames)
		{
			if (!advance(child, direction))
				return null;
			child.frames++;
			if (child.y + height > rows * size)
				return null;
			if (!grounded(child))
				inAir = true;
			else if (inAir || atGoal(child, goalX, goalY))
				break;
		}
		return child;
	}

	static function moves(state:PlatformerState):Array<FlxPlatformerMove>
	{
		var result:Array<FlxPlatformerMove> = [];
		while (state.parent != null)
		{
			// Walk backwards. A jump starts a new run even when the direction stays the same.
			var last = result.length == 0 ? null : result[result.length - 1];
			if (last != null && !last.jump && last.direction == state.direction)
			{
				last.frames += state.frames;
				last.jump = state.jump;
			}
			else
				result.push({direction: state.direction, frames: state.frames, jump: state.jump});
			state = state.parent;
		}
		result.reverse();
		return result;
	}

	// Separation can leave the actor a few ulps inside a tile when replanning.
	function snap(pos:Float, extent:Float):Float
	{
		var near = Math.round(pos / size) * size;
		if (Math.abs(pos - near) < 1e-8)
			return near;
		var far = Math.round((pos + extent) / size) * size - extent;
		return Math.abs(pos - far) < 1e-8 ? far : pos;
	}

	inline function atGoal(state:PlatformerState, col:Int, row:Int):Bool
	{
		return Math.floor((state.x + width / 2) / size) == col && Math.ceil((state.y + height) / size) - 1 == row;
	}

	function grounded(state:PlatformerState):Bool
	{
		var feet = state.y + height;
		var row = Math.round(feet / size);
		return state.vy == 0 && feet == row * size && blocked(false, row, state.x, state.x + width);
	}

	function advance(state:PlatformerState, direction:Int):Bool
	{
		// Match FlxObject.updateMotion's midpoint velocities, with horizontal drag on release.
		var vx = state.vx + direction * acceleration;
		if (direction == 0)
			vx = vx > 0 ? Math.max(0, vx - acceleration) : Math.min(0, vx + acceleration);
		vx = Math.max(-maxSpeed, Math.min(vx, maxSpeed));
		var vy = state.vy + gravity;
		var dx = (state.vx + vx) * dt / 2;
		var dy = (state.vy + vy) * dt / 2;
		state.vx = vx;
		state.vy = vy;
		var oldX = state.x;
		state.x = sweep(state, true, dx, dy);
		state.y = sweep(state, false, dy);
		// FlxObject also checks last.x for vertical collisions. Discard a diagonal
		// corner entry if no contacted tile overlaps both horizontal positions.
		if (vy != 0 && state.vy == 0 && state.x != oldX)
		{
			var row = dy > 0 ? Math.round((state.y + height) / size) : Math.round(state.y / size) - 1;
			var low = Math.max(oldX, state.x);
			var high = Math.min(oldX, state.x) + width;
			return low < high && blocked(false, row, low, high);
		}
		return true;
	}

	// Scan every tile face crossed by the leading edge, even for motion over a tile per tick.
	function sweep(state:PlatformerState, horizontal:Bool, delta:Float, dy:Float = 0):Float
	{
		var pos = horizontal ? state.x : state.y;
		if (delta == 0)
			return pos;
		var low = horizontal ? state.y : state.x;
		var high = low + (horizontal ? height : width);
		// The tilemap selects tiles at the new y, while separateX checks the old y.
		// An actor clearing a ledge on this tick should keep its horizontal momentum.
		if (horizontal && Math.abs(dy) < height)
		{
			low += Math.max(0, dy);
			high += Math.min(0, dy);
		}
		var forward = delta > 0;
		var offset = forward ? (horizontal ? width : height) : 0;
		var edge = pos + offset;
		var plane = forward ? Math.ceil(edge / size) : Math.floor(edge / size);
		var end = (edge + delta) / size;
		// FlxObject.separate needs overlap. Exact contact alone does not set touching.
		while (forward ? plane < end : plane > end)
		{
			var cell = forward ? plane : plane - 1;
			if (!horizontal && cell >= rows)
				break;
			if (blocked(horizontal, cell, low, high))
			{
				if (horizontal)
					state.vx = 0;
				else
					state.vy = 0;
				return plane * size - offset;
			}
			plane += forward ? 1 : -1;
		}
		return pos + delta;
	}

	function blocked(horizontal:Bool, cell:Int, low:Float, high:Float):Bool
	{
		if (cell < 0 || (horizontal && cell >= columns))
			return true;
		if (!horizontal && cell >= rows)
			return false;
		for (i in Math.floor(low / size)...Math.ceil(high / size))
			if (tiles[horizontal ? i * columns + cell : cell * columns + i] != 0)
				return true;
		return false;
	}
}

typedef FlxPlatformerSettings =
{
	var tileSize:Float;
	var width:Float;
	var height:Float;
	var fps:Float;
	var gravity:Float;
	var jumpHeight:Float;
	var acceleration:Float;
	var maxSpeed:Float;
}

typedef FlxPlatformerMove =
{
	/** -1 for left, 0 to brake, 1 for right. */
	var direction:Int;
	var frames:Int;
	/** Apply the vertical impulse on the first frame only. */
	var jump:Bool;
}

private class PlatformerState
{
	public var x:Float;
	public var y:Float;
	public var vx:Float;
	public var vy:Float;
	public var parent:PlatformerState;
	public var direction:Int;
	public var jump:Bool;
	public var frames:Int = 0;
	public var distance:Float;

	public function new(x:Float, y:Float, vx:Float, vy:Float)
	{
		this.x = x;
		this.y = y;
		this.vx = vx;
		this.vy = vy;
	}
}
