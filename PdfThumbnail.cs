using System;
using System.IO;
using System.Linq;
using System.Threading.Tasks;
using Windows.Data.Pdf;
using Windows.Storage.Streams;

internal static class PdfThumbnail
{
    private static readonly System.Reflection.MethodInfo[] TaskAdapters =
        typeof(WindowsRuntimeSystemExtensions).GetMethods().Where(method =>
            method.Name == "AsTask" && method.GetParameters().Length == 1).ToArray();

    public static Stream Render(Stream input, uint edge)
    {
        var streamExtensions = typeof(WindowsRuntimeStreamExtensions);
        var adaptInput = streamExtensions.GetMethod("AsRandomAccessStream");
        var adaptOutput = streamExtensions.GetMethod("AsStreamForRead", new[] { typeof(IInputStream) });
        using (var documentInput = (IRandomAccessStream)adaptInput.Invoke(null, new object[] { input }))
        using (var buffer = new InMemoryRandomAccessStream())
        {
            var adaptOperation = TaskAdapters.Single(method => method.IsGenericMethodDefinition &&
                method.GetParameters()[0].ParameterType.Name == "IAsyncOperation`1");
            var operation = PdfDocument.LoadFromStreamAsync(documentInput);
            var task = (Task<PdfDocument>)adaptOperation.MakeGenericMethod(typeof(PdfDocument))
                .Invoke(null, new object[] { operation });
            var document = task.GetAwaiter().GetResult();
            using (var page = document.GetPage(0))
            {
                var options = new PdfPageRenderOptions();
                if (page.Size.Width >= page.Size.Height) options.DestinationWidth = edge;
                else options.DestinationHeight = edge;
                var adaptAction = TaskAdapters.Single(method => method.GetParameters()[0].ParameterType.Name == "IAsyncAction");
                var rendering = (Task)adaptAction.Invoke(null, new object[] { page.RenderToStreamAsync(buffer, options) });
                rendering.GetAwaiter().GetResult();
            }
            buffer.Seek(0);
            var result = new MemoryStream();
            using (var reader = (Stream)adaptOutput.Invoke(null, new object[] { buffer }))
                reader.CopyTo(result);
            result.Position = 0;
            return result;
        }
    }
}
