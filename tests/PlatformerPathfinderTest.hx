import flixel.FlxObject;
import flixel.addons.tile.FlxPlatformerPathfinder;
import flixel.tile.FlxTilemap;
import openfl.display.BitmapData;

// From the repository root with Flixel installed:
// haxe -lib flixel --macro "flixel.system.macros.FlxDefines.run()" --remap flash:openfl -cp . -cp tests -main PlatformerPathfinderTest --interp
class PlatformerPathfinderTest
{
	static function main()
	{
		var gap = [for (i in 0...60) i < 50 || (i >= 52 && i <= 54) ? 0 : 1];
		check(gap, 18, 64, 5, 4);
		check(gap, 82, 64, 1, 4);
		check(gap, 82, 64, 8, 4);
		check(gap, 18, 64, 1, 4);
		check([for (i in 0...60) i >= 30 && i < 40 ? 1 : gap[i]], 18, 64, 5, 4, false);
		check([for (i in 0...60) i < 50 || (i >= 52 && i < 59) ? 0 : 1], 18, 64, 9, 4, false);

		check([for (i in 0...60) i >= 42 ? 1 : 0], 18, 64, 2, 3);
		var step = [for (i in 0...60) i >= 45 ? 1 : 0];
		check(step, 18, 64, 5, 3);
		check(step, 82, 48, 2, 4);
		var stairs = [for (i in 0...60) i >= 44 || (i >= 37 && i <= 39) ? 1 : 0];
		check(stairs, 18, 64, 8, 2);
	}

	static function check(tiles:Array<Int>, x:Int, y:Int, col:Int, row:Int, reachable = true)
	{
		var map = new FlxTilemap();
		map.loadMapFromArray(tiles, 10, 6, new BitmapData(32, 16, true, 0xFFFFFFFF), 16, 16);
		var actor = new FlxObject(x, y, 12, 16);
		actor.acceleration.y = actor.drag.x = 720;
		actor.maxVelocity.set(120, 0);
		var finder = new FlxPlatformerPathfinder(map.getData(true), map.widthInTiles, {
			tileSize: 16, width: 12, height: 16, fps: 60, gravity: 720, jumpHeight: 40, acceleration: 720, maxSpeed: 120
		});

		function tick()
		{
			actor.update(1 / 60);
			FlxObject.separate(actor, map);
		}

		tick(); // Establish initial floor contact.
		var path = finder.findPath(actor.x, actor.y, col, row);
		if ((path != null) != reachable)
			throw 'Unexpected reachability from ($x, $y) to tile ($col, $row)';
		if (path != null)
		{
			for (move in path)
			{
				if (move.frames < 1 || Math.abs(move.direction) > 1)
					throw "Invalid input";
				if (move.jump)
				{
					if (!actor.isTouching(DOWN))
						throw "Jump before landing";
					actor.velocity.y = -finder.jumpSpeed;
				}
				actor.acceleration.x = move.direction * 720;
				for (_ in 0...move.frames)
					tick();
			}
			if (!actor.isTouching(DOWN) || Math.floor((actor.x + actor.width / 2) / 16) != col
				|| Math.abs(actor.y + actor.height - (row + 1) * 16) > 1e-8)
				throw 'Missed tile ($col, $row)';
			var again = finder.findPath(actor.x, actor.y, col, row, actor.velocity.x, actor.velocity.y);
			if (again == null || again.length != 0)
				throw "Already at goal";
		}
		actor.destroy();
		map.destroy();
	}
}
