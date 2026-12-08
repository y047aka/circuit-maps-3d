module Circuit.Shape exposing
    ( Shape, Mark, Point, fromMarks
    , length, marks
    , Position, at
    )

{-| A circuit's lap as a line on the ground, each point of it marked with how
far round the lap it is.

@docs Shape, Mark, Point, fromMarks
@docs length, marks
@docs Position, at

-}

import Array exposing (Array)
import Length exposing (Length)
import Quantity


type Shape
    = Shape
        { marks : Array Mark
        , length : Length
        }


{-| A point of the line, `metres` round the lap from the finish line.
-}
type alias Mark =
    { x : Float
    , y : Float
    , metres : Length
    }


type alias Point =
    { x : Float
    , y : Float
    }


{-| The marks in the order the lap is driven, from the finish line and back to
it: the last is the first again, marked with the whole lap's length.
-}
fromMarks : List Mark -> Shape
fromMarks list =
    let
        array =
            Array.fromList list
    in
    Shape
        { marks = array
        , length =
            Array.get (Array.length array - 1) array
                |> Maybe.map .metres
                |> Maybe.withDefault Quantity.zero
        }


length : Shape -> Length
length (Shape shape) =
    shape.length


marks : Shape -> List Mark
marks (Shape shape) =
    Array.toList shape.marks


{-| A place on the line, and which way the lap runs there as a vector one metre
long.
-}
type alias Position =
    { x : Float
    , y : Float
    , heading : Point
    }


{-| Where on the line a distance round the lap falls. A distance past the end
of the lap, or short of its start, is taken round the lap again.

    import Length exposing (meters)

    square : Shape
    square =
        fromMarks
            [ { x = 0, y = 0, metres = meters 0 }
            , { x = 10, y = 0, metres = meters 10 }
            , { x = 10, y = 10, metres = meters 20 }
            , { x = 0, y = 10, metres = meters 30 }
            , { x = 0, y = 0, metres = meters 40 }
            ]

    at (meters 15) square
    --> { x = 10, y = 5, heading = { x = 0, y = 1 } }

    at (meters 45) square
    --> { x = 5, y = 0, heading = { x = 1, y = 0 } }

-}
at : Length -> Shape -> Position
at metres (Shape shape) =
    let
        wrapped =
            if Quantity.greaterThanZero shape.length then
                let
                    laps =
                        Quantity.float (toFloat (floor (Quantity.ratio metres shape.length)))
                in
                Quantity.difference metres (Quantity.timesUnitless laps shape.length)

            else
                Quantity.zero

        i =
            lastAtOrBefore wrapped shape.marks 0 (Array.length shape.marks - 1)
    in
    case ( Array.get i shape.marks, Array.get (i + 1) shape.marks ) of
        ( Just a, Just b ) ->
            between a b wrapped

        ( Just a, Nothing ) ->
            { x = a.x, y = a.y, heading = { x = 0, y = 0 } }

        ( Nothing, _ ) ->
            { x = 0, y = 0, heading = { x = 0, y = 0 } }


{-| The index of the last mark at or before `metres`, between `lo`, which is,
and `hi`, which is not unless it is the only one left.
-}
lastAtOrBefore : Length -> Array Mark -> Int -> Int -> Int
lastAtOrBefore metres array lo hi =
    if hi - lo <= 1 then
        lo

    else
        let
            mid =
                (lo + hi) // 2
        in
        case Array.get mid array of
            Just mark ->
                if mark.metres |> Quantity.lessThanOrEqualTo metres then
                    lastAtOrBefore metres array mid hi

                else
                    lastAtOrBefore metres array lo mid

            Nothing ->
                lo


between : Mark -> Mark -> Length -> Position
between a b metres =
    let
        span =
            Quantity.difference b.metres a.metres

        fraction =
            if Quantity.greaterThanZero span then
                Quantity.ratio (Quantity.difference metres a.metres) span

            else
                0
    in
    { x = a.x + fraction * (b.x - a.x)
    , y = a.y + fraction * (b.y - a.y)
    , heading = heading a b
    }


heading : Mark -> Mark -> Point
heading a b =
    let
        dx =
            b.x - a.x

        dy =
            b.y - a.y

        norm =
            sqrt (dx * dx + dy * dy)
    in
    if norm > 0 then
        { x = dx / norm, y = dy / norm }

    else
        { x = 0, y = 0 }
