# CourseBuilder

<p align="center">
<img width="512" height="512" alt="icon_512x512" src="https://github.com/user-attachments/assets/41be3ccd-c198-4b1d-9255-ead5818a0ae0" />
</p>

A macOS desktop app for creating golf course GPS data files. Part of the [SpotGolf](https://spot.golf) project.

CourseBuilder produces JSON files containing tee, green, and hazard coordinates for each hole on a golf course. These files are used by the SpotGolf mobile app for on-course GPS distances.

## Features

- **Course Search** — Find a course by searching OpenGolfAPI, enter it by hand with reverse geocoding, or import a course JSON file
- **Scorecard Import** — Pull names, tees, par, handicaps, yardages, ratings, and slopes from OpenGolfAPI. Clubs with 3 nines are built from the results that pair them up, such as "Vista/Sunshine"
- **Scorecard Check** — Give the course's web page, or its scorecard images or PDFs as files (drag and drop or choose them). [Claude Code](https://claude.com/claude-code) reads the yardages, par, handicaps, ratings, and slopes. The app compares them with OpenGolfAPI's data, fills in what is missing, and asks you to pick a value where they differ. The check can be skipped, with a warning
- **Update Course Info** — Reload names, tees, ratings, slopes, par, handicaps, and yardages from OpenGolfAPI while keeping map data, with the same scorecard check
- **Ratings Table** — See and edit the rating and slope of each round and tee, for men and women, as a scorecard prints them
- **Combo Tees** — Build combo tees from 2 tees, guessed from the tee name and matching yardages
- **OpenStreetMap Import** — When a course is added, import its OSM polygons and centerlines, assign the holes to sub-courses, and remove hole groups that are not part of it
- **Map Editor** — Draw and edit tee, green, fairway, bunker, and water polygons and hole centerlines on Esri World Imagery or USDA NAIP imagery
- **Tile Info** — List each imagery tile in view with its capture date, source, resolution, and accuracy
- **Auto Polygon Tool** — Trace a feature from a click on the imagery
- **Fit to Imagery** — Replace a polygon's outline with one traced from the imagery
- **Elevations** — Fetch point elevations and green surfaces from USGS when a course is added or a shape changes, and leave them empty where USGS has no data
- **Green Heat Map** — See a slope heat map with downhill arrows for each green that has a surface
- **Publish to OpenStreetMap** — Send new, changed, and deleted features back to OSM, including the Cut Out Green, Fix Overlaps, Clean Up Multipolygon, and Fix Course Outline repairs
- **JSON Export** — Check the course for problems, then save it as JSON in the CourseData folder layout

If you would like to help with the project, open a PR. We'll review your PR and add you to the project if it looks good.

## Requirements

| To                | Need                                                                                                           |
|-------------------|----------------------------------------------------------------------------------------------------------------|
| Run               | macOS 27 or later                                                                                              |
| Build             | Xcode 27 or later, [XcodeGen](https://github.com/yonaskolb/XcodeGen) 2.38.0 or later (`brew install xcodegen`) |
| Run the app       | An [OpenGolfAPI](https://opengolfapi.org/developer) API key (free)                                             |
| Check scorecards  | [Claude Code](https://claude.com/claude-code), installed and signed in. It uses your own Claude plan           |
| Publish to OSM    | An [OpenStreetMap](https://www.openstreetmap.org) account                                                      |

## Data Attribution

Scorecard data comes from [OpenGolfAPI](https://opengolfapi.org), which is licensed under the [Open Database License (ODbL) 1.0](https://opendatacommons.org/licenses/odbl/1-0/): © OpenStreetMap contributors (ODbL 1.0) via OpenGolfAPI. See [opengolfapi.org/attribution](https://opengolfapi.org/attribution).

## Building

```bash
# Generate the Xcode project
xcodegen generate

# Build
xcodebuild -scheme CourseBuilder -destination 'platform=macOS' build
```

Or open `CourseBuilder.xcodeproj` in Xcode after running `xcodegen generate`. Run the tests from Xcode with Cmd+U.

## Running

1. Build and run from Xcode, or download a pre-built release (see below)
2. Enter your OpenGolfAPI key when the app asks for it
3. The app then checks that Claude Code is installed and signed in, and tells you how to fix it if not. You can go on without it, but scorecards cannot be checked
4. Sign in to OpenStreetMap in Settings (Cmd+,) if you plan to publish
5. Create a new course by searching for a golf course or entering details manually. Pick its result in OpenGolfAPI, or all of its results for a club with 3 nines
6. Under Verification, give the course's web page or its scorecard files, then settle any differences the app finds. The course's OpenStreetMap data and elevations are fetched before it is added
7. Check the scorecard and ratings in the course details, and fix them by hand or with Update Course Info
8. Switch to the Map Editor tab to draw or fix features and centerlines for each hole
9. Publish your map changes to OpenStreetMap (optional)
10. Export the finished course as JSON

## Downloads

Pre-built releases are available on the [Releases](https://github.com/SpotGolf/CourseBuilder/releases) page.
