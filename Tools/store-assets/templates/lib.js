// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: Apache-2.0
// Modified 2026-12-12 for Stagehand.
//
// Vector device frames, the app icon and paths to simulator captures. Scripts/store-assets.sh
// opens these pages as local files, so they share a classic script.

(function (root) {
    // Screen geometry in pixels, device upright. `radius` is the screen's corner radius, `bezel` the
    // black border around the screen and `rim` the metal edge outside it.
    const DEVICES = {
        iphone: { name: "iPhone", screen: [1206, 2622], radius: 186, bezel: 30, rim: 13, island: { width: 378, height: 111, top: 33 } },
        ipad: { name: "iPad", screen: [2064, 2752], radius: 62, bezel: 86, rim: 11 },
        // Open flat. Upright, the fold runs across the screen; on its side it runs down the middle.
        duo: { name: "iPhone Duo", screen: [2007, 2853], radius: 150, bezel: 40, rim: 14, fold: true },
    };

    // Everything a page reads is found from the templates' own place in the repository, so a page
    // needs no parameters to find its pictures.
    const CAPTURES = "../../../Artifacts/app-store/captures";
    const ICON = "../../../App/Stagehand/Resources/AppIcon.icon";

    let serial = 0;

    /// The address of a capture: `capture("iphone", "session-landscape-chevron")`.
    function capture(device, name) {
        return `${CAPTURES}/${device}/${name}.png`;
    }

    /// Flatten the default Icon Composer layers for the promo images and the SVG export.
    /// The artwork uses vertical sRGB gradients. The first group in icon.json is the front.
    function iconSVG() {
        function read(path) {
            const request = new XMLHttpRequest();
            request.open("GET", `${ICON}/${path}`, false);
            request.send();
            return request.responseText;
        }

        const icon = JSON.parse(read("icon.json"));
        const gradients = [];
        function fill(item) {
            const [start, end] = item["fill-specializations"][0].value["linear-gradient"];
            const id = `stagehand-${gradients.length}`;
            const rgb = colour => colour.slice("srgb:".length).split(",").slice(0, 3)
                .map(channel => Math.round(Number(channel) * 255)).join(",");
            gradients.push(`<linearGradient id="${id}" x2="0" y2="1">
  <stop stop-color="rgb(${rgb(start)})"/><stop offset="1" stop-color="rgb(${rgb(end)})"/>
</linearGradient>`);
            return `url(#${id})`;
        }

        const background = fill(icon);
        const layers = icon.groups.flatMap(group => group.layers).reverse().map(layer => {
            const source = read(`Assets/${encodeURIComponent(layer["image-name"])}`);
            const shape = source.replace(/^[\s\S]*?<svg[^>]*>/, "").replace(/<\/svg>\s*$/, "");
            return `<g opacity="${layer.opacity}" fill="${fill(layer)}">${shape.replaceAll(' fill="#ffffff"', "")}</g>`;
        });
        return `<svg class="app-icon" xmlns="http://www.w3.org/2000/svg" viewBox="0 0 1024 1024">
<defs>
  ${gradients.join("\n")}
  <clipPath id="icon-shape"><rect width="1024" height="1024" rx="230"/></clipPath>
</defs>
<g clip-path="url(#icon-shape)">
  <rect width="1024" height="1024" fill="${background}"/>
  ${layers.join("\n")}
</g>
</svg>`;
    }

    /// An SVG of a device holding `href` as its screen. The viewBox is the device's outer size in
    /// screen pixels, so the same drawing serves at any scale.
    function frameSVG(key, options = {}) {
        const device = DEVICES[key];
        const landscape = options.landscape ?? false;
        const [w, h] = landscape ? [device.screen[1], device.screen[0]] : device.screen;
        const edge = device.bezel + device.rim;
        const W = w + 2 * edge, H = h + 2 * edge;
        const id = `frame${++serial}`;
        const outer = device.radius + edge;
        const parts = [];
        parts.push(`<svg class="device-frame" xmlns="http://www.w3.org/2000/svg" xmlns:xlink="http://www.w3.org/1999/xlink" viewBox="0 0 ${W} ${H}" data-screen="${edge} ${edge} ${w} ${h}">`);
        parts.push(`<defs>
  <clipPath id="${id}-clip"><rect x="${edge}" y="${edge}" width="${w}" height="${h}" rx="${device.radius}"/></clipPath>
  <linearGradient id="${id}-rim" x1="0" y1="0" x2="1" y2="1">
    <stop offset="0" stop-color="#8e8e93"/><stop offset="0.25" stop-color="#48484a"/>
    <stop offset="0.6" stop-color="#2c2c2e"/><stop offset="1" stop-color="#636366"/>
  </linearGradient>
  <linearGradient id="${id}-fold" x1="0" y1="0" x2="${landscape ? 1 : 0}" y2="${landscape ? 0 : 1}">
    <stop offset="0" stop-color="#000" stop-opacity="0"/><stop offset="0.5" stop-color="#000" stop-opacity="0.09"/>
    <stop offset="1" stop-color="#000" stop-opacity="0"/>
  </linearGradient>
</defs>`);
        parts.push(`<rect width="${W}" height="${H}" rx="${outer}" fill="url(#${id}-rim)"/>`);
        parts.push(`<rect x="${device.rim}" y="${device.rim}" width="${W - 2 * device.rim}" height="${H - 2 * device.rim}" rx="${outer - device.rim}" fill="#050506"/>`);
        if (options.href) {
            parts.push(`<image href="${options.href}" xlink:href="${options.href}" x="${edge}" y="${edge}" width="${w}" height="${h}" preserveAspectRatio="none" clip-path="url(#${id}-clip)"/>`);
        } else {
            parts.push(`<rect id="screen" x="${edge}" y="${edge}" width="${w}" height="${h}" rx="${device.radius}" fill="#1c1c1e"/>`);
        }
        if (device.island) {
            const { width, height, top } = device.island;
            const rect = landscape
                ? { x: edge + top, y: edge + (h - width) / 2, width: height, height: width }
                : { x: edge + (w - width) / 2, y: edge + top, width, height };
            parts.push(`<rect x="${rect.x}" y="${rect.y}" width="${rect.width}" height="${rect.height}" rx="${height / 2}" fill="#000"/>`);
        }
        if (device.fold) {
            const band = 34;
            parts.push(landscape
                ? `<rect x="${edge + w / 2 - band / 2}" y="${edge}" width="${band}" height="${h}" fill="url(#${id}-fold)"/>`
                : `<rect x="${edge}" y="${edge + h / 2 - band / 2}" width="${w}" height="${band}" fill="url(#${id}-fold)"/>`);
        }
        // A hairline of light where the screen meets the bezel, so a dark picture still has an edge.
        parts.push(`<rect x="${edge - 1.5}" y="${edge - 1.5}" width="${w + 3}" height="${h + 3}" rx="${device.radius + 1.5}" fill="none" stroke="#fff" stroke-opacity="0.07" stroke-width="3"/>`);
        parts.push(`</svg>`);
        return parts.join("\n");
    }

    /// The outer width over height of a framed device.
    function frameAspect(key, landscape) {
        const device = DEVICES[key];
        const edge = 2 * (device.bezel + device.rim);
        const [w, h] = landscape ? [device.screen[1], device.screen[0]] : device.screen;
        return (w + edge) / (h + edge);
    }

    /// Query parameters of the page, with defaults.
    function parameters(defaults) {
        const query = new URLSearchParams(root.location.search);
        const result = { ...defaults };
        for (const [key, value] of query) result[key] = value;
        return result;
    }

    /// Outlines an "art safe area" given in pixels of the final asset, when the page is asked for guides.
    function drawGuide(canvas, area, full) {
        const guide = document.createElement("div");
        guide.className = "guide";
        guide.style.cssText = `position:absolute;left:${(area.x / full.width) * 100}%;top:${(area.y / full.height) * 100}%;` +
            `width:${(area.width / full.width) * 100}%;height:${(area.height / full.height) * 100}%;` +
            "outline:2px dashed #0ff;box-shadow:0 0 0 9999px rgba(0,0,0,0.35);z-index:10;pointer-events:none";
        canvas.appendChild(guide);
    }

    /// Positions a framed device on the canvas. Positions are in pixels of the finished
    /// asset (`full.width` across): `x`, `y` is the device's centre and `width` its outer width.
    /// `aux` marks supporting artwork, which is dimmed a little so the main device stays the subject.
    function placeDevice(canvas, full, item) {
        const unit = canvas.getBoundingClientRect().width / full.width;
        const element = document.createElement("div");
        element.className = "device shadowed" + (item.aux ? " aux" : "");
        const height = item.width / frameAspect(item.device, item.landscape);
        element.style.cssText = `position:absolute;left:${(item.x - item.width / 2) * unit}px;top:${(item.y - height / 2) * unit}px;` +
            `width:${item.width * unit}px;height:${height * unit}px;transform:rotate(${item.rotate ?? 0}deg)`;
        element.innerHTML = frameSVG(item.device, { landscape: item.landscape, href: item.shot });
        canvas.appendChild(element);
        return element;
    }

    root.Store = { DEVICES, capture, iconSVG, frameSVG, frameAspect, parameters, drawGuide, placeDevice };
})(window);
